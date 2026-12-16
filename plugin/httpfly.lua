if vim.g.loaded_httpfly then
  return
end
vim.g.loaded_httpfly = true

local env = require("httpfly.env")
local runner = require("httpfly.runner")

require("httpfly.treesitter").setup()
require("httpfly.blink").setup()

vim.api.nvim_create_user_command("HttpEnv", function(opts)
  if opts.args ~= "" then
    env.set(opts.args, 0)
  else
    env.pick(0)
  end
end, {
  nargs = "?",
  complete = function(arglead)
    return env.complete(arglead, 0)
  end,
  desc = "Select or set the httpfly environment for the current .http file",
})

vim.api.nvim_create_user_command("HttpSend", function()
  runner.send_current()
end, { desc = "Send the http request under the cursor via httpfly" })

vim.api.nvim_create_user_command("HttpSendAll", function()
  runner.send_all()
end, { desc = "Send all http requests in the current file via httpfly" })

vim.api.nvim_create_user_command("HttpCancel", function()
  runner.cancel()
end, { desc = "Stop the httpfly send that's still running" })

vim.api.nvim_create_user_command("HttpExport", function()
  runner.export()
end, { desc = "Copy the shown result as Markdown and open it in a buffer" })

vim.api.nvim_create_user_command("HttpHistory", function()
  runner.show_history()
end, { desc = "Show the newest saved result in the result pane, to browse history with [h/]h" })

vim.api.nvim_create_user_command("HttpEnvVars", function()
  env.show_vars(0)
end, { desc = "Show variables of the currently selected httpfly environment" })

vim.api.nvim_create_user_command("HttpSessionClear", function()
  runner.session_clear()
end, { desc = "Clear the persisted client.global variables shared between separate sends" })
