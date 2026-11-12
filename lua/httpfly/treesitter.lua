-- Tree-sitter injections for .http files.
--
-- The http grammar's own injections query (nvim-treesitter) injects
-- `{% ... %}` scripts as JavaScript, JetBrains' default, unless a `# @lang`
-- comment names another language, and injects nothing at all for a script
-- right after any other comment (a pre-request script after `# @name X`).
-- httpfly runs every script as Lua, so this replaces that query with one
-- that always injects Lua. `vim.treesitter.query.set` replaces every runtime
-- file of the query, so the body and comment injections are repeated here.
local M = {}

M.injections = [[
((comment) @injection.content
  (#set! injection.language "comment"))

((json_body) @injection.content
  (#set! injection.language "json"))

((xml_body) @injection.content
  (#set! injection.language "xml"))

((graphql_data) @injection.content
  (#set! injection.language "graphql"))

; The script node includes its {% and %} delimiters.
((script) @injection.content
  (#offset! @injection.content 0 2 0 -2)
  (#set! injection.language "lua"))
]]

-- Must run before a buffer's http parser is created (the parser reads the
-- query once), i.e. at plugin load, which comes before the first FileType.
function M.setup()
  local ok, loaded = pcall(vim.treesitter.language.add, "http")
  if ok and loaded and not pcall(vim.treesitter.query.parse, "http", M.injections) then
    return -- the installed grammar doesn't match this query: keep its default
  end
  -- Without the parser installed yet, 0.11+ stores the text and parses it on
  -- first use; 0.10 parses it here and fails, keeping the default.
  pcall(vim.treesitter.query.set, "http", "injections", M.injections)
end

return M
