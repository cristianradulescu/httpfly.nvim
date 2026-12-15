-- Registers the plugin's snippets/http.json with blink.cmp, so they show up
-- in http buffers without the user touching their blink config.
--
-- blink.cmp's setup() replaces its config table, which would drop a provider
-- added before it, so this only registers once blink is loaded (and, since
-- plugin managers call setup right after loading it, set up). It's attempted
-- on every InsertEnter in an http buffer until it succeeds: that covers blink
-- loaded at startup and blink lazy-loaded on InsertEnter alike.
local M = {}

local SOURCE_ID = "httpfly"

local done = false

-- <plugin>/lua/httpfly/blink.lua -> <plugin>/snippets. Not
-- nvim_get_runtime_file("snippets/http.json"): friendly-snippets ships a file
-- of that name too, and may come first on the runtimepath.
local function snippets_dir()
  local file = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p")
  return vim.fs.joinpath(vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(file))), "snippets")
end

function M.try_register()
  if done then
    return
  end
  if not require("httpfly.config").options.snippets then
    done = true
    return
  end
  local cmp = package.loaded["blink.cmp"]
  if type(cmp) ~= "table" or type(cmp.add_source_provider) ~= "function" then
    return -- not loaded yet (or a blink without the runtime API)
  end
  done = true

  local ok, err = pcall(function()
    -- The user registered one of the same id themselves: leave theirs alone.
    if require("blink.cmp.config").sources.providers[SOURCE_ID] then
      return
    end
    cmp.add_source_provider(SOURCE_ID, {
      name = "httpfly",
      module = "blink.cmp.sources.snippets",
      opts = {
        -- The default preset reads VS Code-format files; the luasnip and
        -- mini.snippets presets ignore search_paths.
        preset = "default",
        search_paths = { snippets_dir() },
        friendly_snippets = false,
        global_snippets = {},
      },
    })
    cmp.add_filetype_source("http", SOURCE_ID)
  end)
  if not ok then
    vim.notify("httpfly: could not register snippets with blink.cmp: " .. tostring(err), vim.log.levels.WARN)
  end
end

function M.setup()
  local group = vim.api.nvim_create_augroup("httpfly_blink", { clear = true })
  vim.api.nvim_create_autocmd("InsertEnter", {
    group = group,
    callback = function(args)
      if vim.bo[args.buf].filetype ~= "http" then
        return
      end
      M.try_register()
      if done then
        return true -- delete the autocmd
      end
    end,
  })
end

return M
