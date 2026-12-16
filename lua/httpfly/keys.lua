-- the keys of a .http buffer (EDITOR) and of a result (result_groups()):
-- each list both binds the keys and builds the `g?` legend (help_keymap),
-- a floating window listing them grouped, so the two can't drift apart.
local config = require("httpfly.config")

local M = {}

-- the .http buffer's keys (bound when the `keymaps` option is on), in the
-- groups the legend shows. Each entry is { lhs, rhs, description }.
M.EDITOR = {
  {
    title = "Send",
    maps = {
      { "<leader>hs", "<cmd>HttpSend<cr>", "send the request under the cursor (:HttpSend)" },
      { "<leader>ha", "<cmd>HttpSendAll<cr>", "send every request in the file (:HttpSendAll)" },
      { "<leader>hx", "<cmd>HttpCancel<cr>", "cancel the running send (:HttpCancel)" },
    },
  },
  {
    title = "Results",
    maps = {
      { "<leader>hm", "<cmd>HttpExport<cr>", "export the shown result as Markdown (:HttpExport)" },
      { "<leader>hh", "<cmd>HttpHistory<cr>", "show the newest saved result (:HttpHistory)" },
    },
  },
  {
    title = "Environment",
    maps = {
      { "<leader>he", "<cmd>HttpEnv<cr>", "pick the environment (:HttpEnv)" },
      { "<leader>hv", "<cmd>HttpEnvVars<cr>", "show the environment's variables (:HttpEnvVars)" },
      { "<leader>hc", "<cmd>HttpSessionClear<cr>", "clear variables persisted by scripts (:HttpSessionClear)" },
    },
  },
}

-- a result's keys (the pane or an opened history file), in the groups the
-- legend shows. Each entry is { lhs, action, description, pane = bool };
-- lhs comes from a *_keymap option (false = off), action takes the result
-- buffer (nil: a built-in key listed but not bound), and a `pane` entry
-- is only the result pane's, not an opened history file's.
function M.result_groups()
  local o = config.options
  local view = require("httpfly.view")
  local history = require("httpfly.history")
  local preview = require("httpfly.preview")
  return {
    {
      title = "Navigate",
      maps = {
        { o.jump_keymap, view.jump, "on a summary row: jump to its request; on a section: toggle it" },
        {
          o.request_next_keymap,
          function(buf)
            view.step_request(buf, 1)
          end,
          "next request",
        },
        {
          o.request_prev_keymap,
          function(buf)
            view.step_request(buf, -1)
          end,
          "previous request",
        },
        { "za zR zM", nil, "toggle a section / open all / close all" },
      },
    },
    {
      title = "Values",
      maps = {
        { o.preview_keymap, preview.show, "show the full value under the cursor" },
      },
    },
    {
      title = "History",
      maps = {
        {
          o.history_prev_keymap,
          function(buf)
            history.step(buf, -1)
          end,
          "previous (older) saved result",
        },
        {
          o.history_next_keymap,
          function(buf)
            history.step(buf, 1)
          end,
          "next (newer) saved result",
        },
      },
    },
    {
      title = "Window",
      maps = {
        {
          "q",
          function()
            vim.cmd("close")
          end,
          "close the result pane",
          pane = true,
        },
      },
    },
  }
end

local function enabled(lhs)
  return lhs and lhs ~= ""
end

-- shows a floating legend of `groups` (EDITOR's shape) titled `title`;
-- q, <Esc> or the help key again closes it, and so does leaving it
function M.show(title, groups)
  local lines, marks = {}, {}
  local key_width = 0
  for _, group in ipairs(groups) do
    for _, m in ipairs(group.maps) do
      if enabled(m[1]) then
        key_width = math.max(key_width, vim.fn.strdisplaywidth(m[1]))
      end
    end
  end

  for _, group in ipairs(groups) do
    local entries = vim.tbl_filter(function(m)
      return enabled(m[1])
    end, group.maps)
    if #entries > 0 then
      if #lines > 0 then
        table.insert(lines, "")
      end
      table.insert(lines, " " .. group.title)
      table.insert(marks, { #lines - 1, "Title", 0, -1 })
      for _, m in ipairs(entries) do
        local pad = string.rep(" ", key_width - vim.fn.strdisplaywidth(m[1]))
        table.insert(lines, "   " .. m[1] .. pad .. "  " .. m[3])
        table.insert(marks, { #lines - 1, "Special", 3, 3 + #m[1] })
      end
    end
  end
  local help = config.options.help_keymap
  if #lines > 0 then
    table.insert(lines, "")
  end
  table.insert(lines, " q / <Esc> / " .. help .. " close")
  table.insert(marks, { #lines - 1, "Comment", 0, -1 })

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  local ns = vim.api.nvim_create_namespace("httpfly_keys")
  for _, mark in ipairs(marks) do
    vim.api.nvim_buf_add_highlight(buf, ns, mark[2], mark[1], mark[3], mark[4])
  end

  local width = 0
  for _, line in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(line))
  end
  width = math.min(width + 1, vim.o.columns - 4)
  local height = math.min(#lines, vim.o.lines - 4)

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    row = math.floor((vim.o.lines - height) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2),
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    title = title,
    title_pos = "center",
  })

  local function close()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end
  for _, key in ipairs({ "q", "<Esc>", help }) do
    vim.keymap.set("n", key, close, { buffer = buf, nowait = true })
  end
  vim.api.nvim_create_autocmd("WinLeave", { buffer = buf, once = true, callback = close })
end

-- binds the help key in a .http buffer: its keymaps (from EDITOR, when
-- the `keymaps` option is on) and the legend of them
function M.bind_editor(buf)
  if not config.options.keymaps then
    return
  end
  for _, group in ipairs(M.EDITOR) do
    for _, m in ipairs(group.maps) do
      vim.keymap.set("n", m[1], m[2], { buffer = buf, desc = "httpfly: " .. m[3] })
    end
  end
  local help = config.options.help_keymap
  if enabled(help) then
    vim.keymap.set("n", help, function()
      M.show(" httpfly keys ", M.EDITOR)
    end, { buffer = buf, desc = "httpfly: show keys" })
  end
end

-- the right-aligned winbar hint pointing at the legend, or "" with no
-- help key
function M.winbar_hint()
  local help = config.options.help_keymap
  if not enabled(help) then
    return ""
  end
  return "%=%#Comment#" .. help:gsub("%%", "%%%%") .. " keys%*"
end

local function set_result_winbar(win)
  vim.api.nvim_set_option_value("winbar", M.winbar_hint(), { scope = "local", win = win })
end

-- binds result buffer buf's keys from result_groups() (`pane` entries
-- only with opts.pane, i.e. in the result pane) and the help key's legend
-- of them, and shows the winbar hint in every window showing buf
function M.bind_result(buf, opts)
  local pane = opts and opts.pane
  local groups = {}
  for _, group in ipairs(M.result_groups()) do
    local maps = vim.tbl_filter(function(m)
      return pane or not m.pane
    end, group.maps)
    table.insert(groups, { title = group.title, maps = maps })
    for _, m in ipairs(maps) do
      if enabled(m[1]) and m[2] then
        vim.keymap.set("n", m[1], function()
          m[2](buf)
        end, { buffer = buf, nowait = m.pane, silent = true, desc = "httpfly: " .. m[3] })
      end
    end
  end
  local help = config.options.help_keymap
  if not enabled(help) then
    return
  end
  vim.keymap.set("n", help, function()
    M.show(" httpfly result keys ", groups)
  end, { buffer = buf, desc = "httpfly: show result keys" })
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    set_result_winbar(win)
  end
  vim.api.nvim_create_autocmd("BufWinEnter", {
    buffer = buf,
    callback = function()
      set_result_winbar(vim.api.nvim_get_current_win())
    end,
  })
end

return M
