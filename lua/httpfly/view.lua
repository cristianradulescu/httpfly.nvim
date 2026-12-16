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

-- buf -> the renderer's meta for what it shows ({ anchors, jumps?, folds? },
-- see format.render_decoded()), plus fold_at: fold start line -> fold
local metas = {}

-- manual folds are per window, so they're (re)created in every window
-- showing buf: on paint, and when buf enters another window. With no
-- folds to show, the ones a previous paint made are removed. `reset`
-- false keeps a window's folds if it has them already (BufWinEnter back
-- into a window that had buf keeps what the user opened and closed).
local function apply_folds(buf, win, reset)
  local meta = metas[buf]
  local folds = meta and meta.folds
  vim.api.nvim_win_call(win, function()
    if not folds then
      vim.cmd("silent! normal! zE")
      return
    end
    if not reset and folds[1] and vim.fn.foldlevel(folds[1].start) > 0 then
      return
    end
    local function set(name, value)
      vim.api.nvim_set_option_value(name, value, { scope = "local", win = win })
    end
    set("foldmethod", "manual")
    set("foldenable", true)
    set("foldminlines", 0)
    set("foldtext", "v:lua.require'httpfly.view'.foldtext()")
    vim.cmd("silent! normal! zE")
    for _, f in ipairs(folds) do
      vim.cmd(string.format("%d,%dfold", f.start, f.stop))
      if f.open then
        vim.cmd(string.format("%dfoldopen", f.start))
      end
    end
  end)
end

vim.api.nvim_create_autocmd("BufWinEnter", {
  group = vim.api.nvim_create_augroup("httpfly_view", { clear = true }),
  callback = function(ev)
    if metas[ev.buf] and metas[ev.buf].folds then
      apply_folds(ev.buf, vim.api.nvim_get_current_win(), false)
    end
  end,
})

vim.api.nvim_create_autocmd({ "BufWipeout" }, {
  group = vim.api.nvim_create_augroup("httpfly_view_cleanup", { clear = true }),
  callback = function(ev)
    metas[ev.buf] = nil
    shown[ev.buf] = nil
  end,
})

-- 'foldtext' of a closed section: "▸ Response headers (3)  Accept · ..."
function M.foldtext()
  local meta = metas[vim.api.nvim_get_current_buf()]
  local f = meta and meta.fold_at and meta.fold_at[vim.v.foldstart]
  if not f then
    return vim.fn.foldtext()
  end
  local chunks = { { "▸ " .. f.title, "Statement" } }
  if f.detail and f.detail ~= "" then
    chunks[2] = { "  " .. f.detail, "Comment" }
  end
  return chunks
end

-- replaces buf's lines (kept non-modifiable) and its highlights
-- ({ line (1-based), col_start, col_end, group } entries), and registers
-- the truncation map for `K`. `filetype` defaults to M.filetype.
-- `meta` is the renderer's (see format.render_decoded()): request anchors
-- for ]r/[r, summary-row jumps and folds, all optional.
function M.paint(buf, lines, truncations, highlights, filetype, meta)
  shown[buf] = nil
  local had_folds = metas[buf] and metas[buf].folds
  metas[buf] = meta
  if meta and meta.folds then
    meta.fold_at = {}
    for _, f in ipairs(meta.folds) do
      meta.fold_at[f.start] = f
    end
  end
  preview.set(buf, truncations or {})
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = filetype or M.filetype
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, h in ipairs(highlights or {}) do
    vim.api.nvim_buf_add_highlight(buf, ns, h[4], h[1] - 1, h[2], h[3])
  end
  if had_folds or (meta and meta.folds) then
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      apply_folds(buf, win, true)
    end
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

-- moves to the next (dir 1) or previous (dir -1) request title
local function step_request(buf, dir)
  local anchors = metas[buf] and metas[buf].anchors or {}
  local cur = vim.api.nvim_win_get_cursor(0)[1]
  local target
  for _, line in ipairs(anchors) do
    if (dir > 0 and line > cur and not target) or (dir < 0 and line < cur) then
      target = line
    end
  end
  if target then
    vim.cmd("normal! m'")
    vim.api.nvim_win_set_cursor(0, { target, 0 })
    vim.cmd("normal! zvzt")
  end
end

-- <CR>: on a summary row, jump to its request; on a section heading,
-- toggle its fold; anywhere else, what <CR> normally does
local function jump(buf)
  local meta = metas[buf] or {}
  local line = vim.api.nvim_win_get_cursor(0)[1]
  local target = meta.jumps and meta.jumps[line]
  if target then
    vim.cmd("normal! m'")
    vim.api.nvim_win_set_cursor(0, { target, 0 })
    vim.cmd("normal! zvzt")
  elseif meta.fold_at and meta.fold_at[vim.fn.foldclosed(line) > 0 and vim.fn.foldclosed(line) or line] then
    vim.cmd("normal! za")
  else
    vim.cmd("normal! " .. vim.v.count1 .. "+")
  end
end

-- binds a result buffer's keymaps: `K` (preview_keymap), the full value
-- under the cursor, and the jump_keymap/request_next_keymap/
-- request_prev_keymap navigation (each false = off)
function M.bind_keymaps(buf)
  local o = config.options
  vim.keymap.set("n", o.preview_keymap, function()
    preview.show(buf)
  end, { buffer = buf, desc = "httpfly: show full value under cursor" })
  local maps = {
    { o.jump_keymap, jump, "httpfly: jump to request / toggle section" },
    {
      o.request_next_keymap,
      function()
        step_request(buf, 1)
      end,
      "httpfly: next request",
    },
    {
      o.request_prev_keymap,
      function()
        step_request(buf, -1)
      end,
      "httpfly: previous request",
    },
  }
  for _, m in ipairs(maps) do
    if m[1] and m[1] ~= "" then
      vim.keymap.set("n", m[1], function()
        m[2](buf)
      end, { buffer = buf, desc = m[3] })
    end
  end
end

return M
