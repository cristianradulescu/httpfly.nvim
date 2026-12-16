-- *.httpfly files are saved results (.httpfly/history/): JSON data that
-- history.open() renders exactly like the result pane. Registered here
-- rather than in plugin/ because plugin managers source ftdetect/ at
-- startup even for a plugin lazy-loaded on ft = "http", and the require
-- below then loads it.
vim.api.nvim_create_autocmd("BufReadCmd", {
  group = vim.api.nvim_create_augroup("httpfly_history", { clear = true }),
  pattern = "*.httpfly",
  callback = function(ev)
    require("httpfly.history").open(ev.buf, vim.api.nvim_buf_get_name(ev.buf))
  end,
  desc = "httpfly: render a saved result",
})
