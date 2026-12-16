local M = {}

M.defaults = {
  env_file = "http-client.env.json",
  private_env_file = "http-client.private.env.json",
  keymaps = true,
  max_header_value_len = 100,
  layout = "outline", -- result pane layout: "outline" (summary table, sections in folds) or "unicode" (every section expanded, box-drawn tables)
  preview_keymap = "K",
  help_keymap = "g?", -- in a .http buffer (with `keymaps` on) and in a result: show a legend of the keys; false = off
  jump_keymap = "<CR>", -- in a result: on a summary row, jump to that request; on a fold heading, toggle it; false = off
  request_next_keymap = "]r", -- in a result: jump to the next request; false = off
  request_prev_keymap = "[r", -- in a result: jump to the previous request; false = off
  history_prev_keymap = "[h", -- in a result: show the previous (older) saved result; false = off
  history_next_keymap = "]h", -- in a result: show the next (newer) saved result; false = off
  timeout = nil, -- per-request timeout passed as httpfly's "-timeout", e.g. "2m"; nil = httpfly's default (30s)
  verbose = false, -- pass httpfly's "-v": show a connection trace (DNS, connect, proxy, TLS, redirects) per request
  history_limit = nil, -- keep only the newest N files in .httpfly/history/ after each save; nil = keep all
  snippets = true, -- register snippets/http.json as a blink.cmp source for http buffers, when blink.cmp is installed
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", M.defaults, opts or {})
end

return M
