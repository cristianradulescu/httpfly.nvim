local config = require("httpfly.config")
local session = require("httpfly.session")
local shared = require("httpfly.format.shared")

local M = {}

-- env file path -> selected environment name, scoped per project
local selected = {}

-- applied as defaults to every environment in both the public and private
-- files, dollar-prefixed so it can't collide with a real environment
-- someone names "shared" (matches httpfly's internal/env.go)
local SHARED_KEY = "$shared"

-- wraps every number literal outside a JSON string in quotes, so that it
-- decodes to its literal text ("8080", "1.50", "1e3") -- the form httpfly
-- uses it in -- rather than to a Lua number that tostring() might
-- reformat. Only ever applied to text that already decoded fine as-is.
local function quote_numbers(text)
  local parts, pos, i = {}, 1, 1
  while true do
    local s = text:find('[%"%-%d]', i)
    if not s then
      break
    end
    if text:sub(s, s) == '"' then
      -- skip the whole string, honoring backslash escapes
      local j = s + 1
      while true do
        local q = text:find('[%"\\]', j)
        if not q then
          return text
        end
        if text:sub(q, q) == "\\" then
          j = q + 2
        else
          i = q + 1
          break
        end
      end
    else
      local _, e = text:find("^[%-%+%deE%.]+", s)
      table.insert(parts, text:sub(pos, s - 1))
      table.insert(parts, '"' .. text:sub(s, e) .. '"')
      pos, i = e + 1, e + 1
    end
  end
  table.insert(parts, text:sub(pos))
  return table.concat(parts)
end

local function is_object(v)
  return type(v) == "table" and (next(v) == nil or not vim.islist(v))
end

-- checks a decoded env file the way httpfly's internal/env does: a JSON
-- object of environments, each an object of variables whose values are
-- strings, numbers or booleans (numbers already strings, see
-- quote_numbers()). Booleans are turned into "true"/"false" in place.
local function check_env_file(path, decoded)
  if not is_object(decoded) then
    return path .. ": expected a JSON object of environments"
  end
  for name, vars in pairs(decoded) do
    if vars ~= vim.NIL then
      if not is_object(vars) then
        return string.format("%s: environment %q must be a JSON object of variables", path, name)
      end
      for key, value in pairs(vars) do
        local problem
        if value == vim.NIL then
          problem = "null is not a valid value"
        elseif type(value) == "table" then
          problem = (next(value) ~= nil and vim.islist(value)) and "an array is not a valid value"
            or "an object is not a valid value"
        elseif type(value) == "boolean" then
          vars[key] = tostring(value)
        end
        if problem then
          return string.format(
            "%s: environment %q, variable %q: %s (use a string, number or boolean)",
            path,
            name,
            key,
            problem
          )
        end
      end
    end
  end
end

-- reads one env file: (decoded, nil) on success, ({}, nil) for a file
-- that doesn't exist (that's normal -- either file may be missing), and
-- (nil, message) for one that can't be read, isn't valid JSON, or holds a
-- value httpfly would reject -- so the picker and :HttpEnvVars can say
-- what's wrong instead of reporting "no environments found".
local function read_json(path)
  if not path or not vim.uv.fs_stat(path) then
    return {}
  end
  local f, open_err = io.open(path, "rb")
  if not f then
    return nil, "httpfly: can't read " .. path .. ": " .. tostring(open_err)
  end
  local content = f:read("*a")
  f:close()
  local ok, err = pcall(vim.json.decode, content)
  if not ok then
    return nil, "httpfly: " .. path .. " is not valid JSON: " .. tostring(err)
  end
  local decoded = vim.json.decode(quote_numbers(content))
  local problem = check_env_file(path, decoded)
  if problem then
    return nil, "httpfly: " .. problem
  end
  return decoded
end

-- both env files for a buffer, or nil plus the first file's error message
local function read_env_files(bufnr)
  local public, err = read_json(M.env_file_for_buf(bufnr))
  if not public then
    return nil, nil, err
  end
  local private, private_err = read_json(M.private_env_file_for_buf(bufnr))
  if not private then
    return nil, nil, private_err
  end
  return public, private
end

local function no_env_file_msg()
  return "httpfly: no "
    .. config.options.env_file
    .. " or "
    .. config.options.private_env_file
    .. " found for this file"
end

local function dir_for_buf(bufnr)
  return vim.fn.fnamemodify(vim.api.nvim_buf_get_name(bufnr), ":h")
end

-- httpfly resolves http-client.env.json (and .httpfly/state.json) via its
-- own process cwd only, no upward search of its own -- so this plugin
-- instead does the upward search itself (from the .http file's own
-- directory to the filesystem root) to find where the env file actually
-- lives, and then always launches httpfly with that directory as cwd
-- (M.resolve_cwd() below). This lets a project keep one
-- http-client.env.json at its root while .http files live in
-- subdirectories (e.g. v1/request.http, v2/request.http) -- without this,
-- a real `httpfly run` from a subdir wouldn't see the root env file at
-- all. When no env file is found anywhere upward, cwd falls back to the
-- .http file's own directory, matching the plugin's previous behavior.
-- The closest directory holding either the public file
-- (config.options.env_file) or the private one
-- (config.options.private_env_file) wins, and both are then read from
-- that one directory -- either may be missing, as long as one exists
-- (matching httpfly's own env.Load).
local function find_env_dir(dir)
  local names = { config.options.env_file, config.options.private_env_file }
  local found = vim.fs.find(names, { path = dir, upward = true })[1]
  if not found then
    return nil
  end
  return vim.fn.fnamemodify(found, ":h")
end

-- every top-level key across the public and private files, except
-- "$shared", which isn't itself a selectable environment (same as
-- httpfly's own CLI -- "-env $shared" is an error there). A name defined
-- only in the private file (e.g. a personal "local" environment) is a
-- valid choice too, same as httpfly's own resolution.
local function read_env_names(public_decoded, private_decoded)
  local names = {}
  local function collect(decoded)
    if type(decoded) ~= "table" then
      return
    end
    for k in pairs(decoded) do
      if k ~= SHARED_KEY then
        names[k] = true
      end
    end
  end
  collect(public_decoded)
  collect(private_decoded)

  local list = {}
  for k in pairs(names) do
    table.insert(list, k)
  end
  table.sort(list)
  return list
end

-- layers variables into `vars` in httpfly's own precedence order, lowest
-- to highest: public "$shared" < public <env> < private "$shared" <
-- private <env> -- so a private-file value always wins over a
-- public-file one, and each file's own environment entry still wins over
-- that same file's "$shared" defaults (matches httpfly's internal/env.go
-- Load()).
local function merge_env(vars, public, private, name)
  local function apply(decoded, key)
    if type(decoded) ~= "table" then
      return
    end
    local layer = decoded[key]
    if type(layer) == "table" then
      for k, v in pairs(layer) do
        vars[k] = v
      end
    end
  end
  apply(public, SHARED_KEY)
  apply(public, name)
  apply(private, SHARED_KEY)
  apply(private, name)
end

-- the public env file's path in the directory find_env_dir() found -- it
-- may not exist itself (only the private file might), but it's still the
-- key the selected environment is stored under
function M.env_file_for_buf(bufnr)
  bufnr = bufnr or 0
  local dir = dir_for_buf(bufnr)
  local env_dir = find_env_dir(dir)
  if not env_dir then
    return nil
  end
  return env_dir .. "/" .. config.options.env_file
end

-- the private overlay's path, alongside the public one from
-- env_file_for_buf() -- nil under the same conditions (neither file found
-- upward).
function M.private_env_file_for_buf(bufnr)
  bufnr = bufnr or 0
  local dir = dir_for_buf(bufnr)
  local env_dir = find_env_dir(dir)
  if not env_dir then
    return nil
  end
  return env_dir .. "/" .. config.options.private_env_file
end

-- the directory httpfly itself must be launched with as cwd for this
-- buffer: the directory containing the env file(s) found via the upward
-- search above, or the .http file's own directory if none was found.
-- runner.lua uses this same directory for -- and only for -- vim.system's
-- cwd, so http-client.env.json (plus its optional private overlay) and
-- .httpfly/state.json (all cwd-relative on httpfly's side) are read
-- from/written to the same place this plugin just looked in.
function M.resolve_cwd(bufnr)
  bufnr = bufnr or 0
  local dir = dir_for_buf(bufnr)
  return find_env_dir(dir) or dir
end

function M.get(bufnr)
  local env_file = M.env_file_for_buf(bufnr)
  if not env_file then
    return nil
  end
  return selected[env_file]
end

function M.set(name, bufnr)
  local env_file = M.env_file_for_buf(bufnr)
  if not env_file then
    vim.notify(no_env_file_msg(), vim.log.levels.WARN)
    return
  end
  selected[env_file] = name
  vim.notify("httpfly: environment set to '" .. name .. "'", vim.log.levels.INFO)
end

-- winbar text for the currently selected environment; meant to be called
-- from a winbar expression (e.g. via v:lua), so it defaults to buffer 0
function M.status(bufnr)
  local env_file = M.env_file_for_buf(bufnr or 0)
  if not env_file then
    return ""
  end
  local name = selected[env_file]
  return "env: " .. (name or "(none, :HttpEnv)")
end

-- merged variables (public "$shared"/env, then private "$shared"/env, then
-- session-persisted vars overriding those -- see merge_env() above for the
-- exact precedence) for the environment currently selected for this
-- buffer. `session_keys` is the set of keys present in the persisted
-- state; `env_keys` is the set of keys that already had a value from the
-- env files alone, before persisted state was applied -- the two together
-- let callers tell "session added a new var" apart from "session overrode
-- an existing env var". Values are the strings httpfly itself would use
-- (a number as written in the file, a boolean as "true"/"false"). If an
-- env file is unreadable or invalid, everything is nil except a fifth
-- return value: the message saying why.
function M.vars(bufnr)
  bufnr = bufnr or 0
  local env_file = M.env_file_for_buf(bufnr)
  if not env_file then
    return nil
  end
  local name = selected[env_file]
  if not name then
    return nil
  end

  local public, private, err = read_env_files(bufnr)
  if not public then
    return nil, nil, nil, nil, err
  end
  local vars = {}
  merge_env(vars, public, private, name)

  local env_keys = {}
  for k in pairs(vars) do
    env_keys[k] = true
  end

  local dir = M.resolve_cwd(bufnr)
  local session_vars = session.load(dir, name)
  local session_keys = {}
  for k, v in pairs(session_vars) do
    vars[k] = v
    session_keys[k] = true
  end

  return vars, name, session_keys, env_keys
end

-- plain-text lines in the same box-drawn style as the result pane (a
-- heavy-ruled title, then one entry per variable: its name, a
-- provenance marker if it came from persisted session state, and its
-- value on the indented line below), plus a { line0, col_start, col_end,
-- group } list of highlight spans for the caller to apply once the buffer
-- is populated. Byte offsets, as nvim_buf_add_highlight expects.
local function render_vars(name, vars, session_keys, env_keys)
  local keys = {}
  for k in pairs(vars) do
    table.insert(keys, k)
  end
  table.sort(keys)

  local title = " Environment: " .. shared.one_line(name)
  local rule = string.rep("━", math.max(vim.fn.strdisplaywidth(title) + 1, 20))
  local lines = { rule, title, rule, "" }
  local highlights = {
    { 0, 0, -1, "Comment" },
    { 1, 0, -1, "Title" },
    { 2, 0, -1, "Comment" },
  }

  for _, k in ipairs(keys) do
    local marker = ""
    if session_keys[k] then
      marker = env_keys[k] and "  (overridden by session)" or "  (session)"
    end
    local key = shared.one_line(k)
    table.insert(lines, key .. marker)
    table.insert(highlights, { #lines - 1, 0, #key, "Identifier" })
    if marker ~= "" then
      table.insert(highlights, { #lines - 1, #key, #key + #marker, "WarningMsg" })
    end
    -- value on its own indented line(s) so long unbroken strings like JWTs
    -- wrap naturally in the window instead of pushing the name off-screen;
    -- a multi-line value (e.g. cmd.exec output) gets one line per line,
    -- since a buffer line can't hold a newline
    for _, line in ipairs(shared.split_lines(vars[k])) do
      table.insert(lines, "  " .. line)
      table.insert(highlights, { #lines - 1, 0, -1, "String" })
    end
    table.insert(lines, "")
  end

  if #keys == 0 then
    table.insert(lines, "(no variables)")
    table.insert(highlights, { #lines - 1, 0, -1, "Comment" })
  end

  return lines, highlights
end

function M.show_vars(bufnr)
  bufnr = bufnr or 0
  local vars, name, session_keys, env_keys, err = M.vars(bufnr)
  if err then
    vim.notify(err, vim.log.levels.ERROR)
    return
  end
  if not vars then
    vim.notify("httpfly: no environment selected (use :HttpEnv)", vim.log.levels.WARN)
    return
  end

  local lines, highlights = render_vars(name, vars, session_keys, env_keys)

  local width = math.min(90, math.floor(vim.o.columns * 0.85))
  local rows = 0
  for _, line in ipairs(lines) do
    rows = rows + math.max(1, math.ceil(math.max(vim.fn.strdisplaywidth(line), 1) / width))
  end
  local height = math.min(rows, math.floor(vim.o.lines * 0.7))

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "text"

  local ns = vim.api.nvim_create_namespace("httpfly_env_vars")
  for _, h in ipairs(highlights) do
    vim.api.nvim_buf_add_highlight(buf, ns, h[4], h[1], h[2], h[3])
  end

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "cursor",
    row = 1,
    col = 0,
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    title = " env vars ",
    title_pos = "center",
  })
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = false

  vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = buf, nowait = true, silent = true })
  vim.keymap.set("n", "<esc>", "<cmd>close<cr>", { buffer = buf, nowait = true, silent = true })
  vim.api.nvim_create_autocmd("BufLeave", {
    buffer = buf,
    once = true,
    callback = function()
      if vim.api.nvim_win_is_valid(win) then
        vim.api.nvim_win_close(win, true)
      end
    end,
  })
end

function M.pick(bufnr)
  bufnr = bufnr or 0
  local env_file = M.env_file_for_buf(bufnr)
  if not env_file then
    vim.notify(no_env_file_msg(), vim.log.levels.WARN)
    return
  end

  local public, private, err = read_env_files(bufnr)
  if not public then
    vim.notify(err, vim.log.levels.ERROR)
    return
  end
  local names = read_env_names(public, private)
  if #names == 0 then
    vim.notify("httpfly: no environments found in " .. vim.fn.fnamemodify(env_file, ":h"), vim.log.levels.WARN)
    return
  end

  vim.ui.select(names, { prompt = "Select httpfly environment:" }, function(choice)
    if not choice then
      return
    end
    selected[env_file] = choice
    vim.notify("httpfly: environment set to '" .. choice .. "'", vim.log.levels.INFO)
  end)
end

-- :HttpEnv's argument completion: environment names from both files that
-- start with what's typed so far. An unreadable or invalid file just
-- contributes nothing here; the picker/:HttpEnvVars report it.
function M.complete(arglead, bufnr)
  bufnr = bufnr or 0
  if not M.env_file_for_buf(bufnr) then
    return {}
  end
  local public = read_json(M.env_file_for_buf(bufnr))
  local private = read_json(M.private_env_file_for_buf(bufnr))
  return vim.tbl_filter(function(name)
    return vim.startswith(name, arglead or "")
  end, read_env_names(public, private))
end

return M
