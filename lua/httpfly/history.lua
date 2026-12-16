local config = require("httpfly.config")
local format = require("httpfly.format")
local view = require("httpfly.view")

local M = {}

-- what save() names its files: <YYYYMMDD-HHMMSS-microseconds>.httpfly,
-- which sorts oldest-first by name. Pruning only ever touches files shaped
-- like this (or like the .txt files older versions wrote, so those age out
-- too), never anything else someone put in the directory.
local STAMP = "^%d%d%d%d%d%d%d%d%-%d%d%d%d%d%d%-%d%d%d%d%d%d"
local NAME_PATTERNS = { STAMP .. "%.httpfly$", STAMP .. "%.txt$" }

-- marks a .httpfly file's JSON as a history record, and its layout version
local FORMAT_KEY = "httpfly_history"
local FORMAT_VERSION = 1

local function is_history_name(name)
  for _, pat in ipairs(NAME_PATTERNS) do
    if name:match(pat) then
      return true
    end
  end
  return false
end

-- keeps only the newest `limit` history files in dir
local function prune(dir, limit)
  local names = {}
  for name, kind in vim.fs.dir(dir) do
    if kind == "file" and is_history_name(name) then
      table.insert(names, name)
    end
  end
  table.sort(names)
  for i = 1, #names - limit do
    os.remove(dir .. "/" .. names[i])
  end
end

-- writes a result record ({ command, results, stderr }, see
-- format.render_record()) as JSON to a new .httpfly file under
-- <cwd>/.httpfly/history/. It keeps the data rather than the rendered
-- text, so opening the file (M.open()) renders it exactly like the result
-- pane, highlights and `K` included. A result can hold tokens (headers,
-- bodies, script output), so the file is created 0600 and a history
-- directory created here is 0700. With the history_limit option set, only
-- the newest that many files are kept afterwards; by default every file is
-- kept.
function M.save(record, cwd)
  local dir = cwd .. "/.httpfly/history"
  vim.fn.mkdir(dir, "p", tonumber("700", 8))

  local sec, usec = vim.uv.gettimeofday()
  local filename = os.date("%Y%m%d-%H%M%S", sec) .. string.format("-%06d", usec) .. ".httpfly"
  local path = dir .. "/" .. filename

  -- opened with the mode set at creation (not chmod-ed afterwards), so the
  -- content is never readable by others, not even briefly
  local fd, err = vim.uv.fs_open(path, "w", tonumber("600", 8))
  if not fd then
    vim.notify("httpfly: could not save history: " .. tostring(err), vim.log.levels.WARN)
    return nil
  end
  local data = vim.json.encode({
    [FORMAT_KEY] = FORMAT_VERSION,
    command = record.command,
    results = record.results,
    stderr = record.stderr or "",
  })
  vim.uv.fs_write(fd, data .. "\n")
  vim.uv.fs_close(fd)

  local limit = config.options.history_limit
  if type(limit) == "number" and limit >= 0 then
    prune(dir, math.floor(limit))
  end
  return path
end

-- the BufReadCmd handler for *.httpfly: reads the history record at
-- `path` into buf rendered as the result pane shows it. A file that isn't
-- a history record is shown as is. The buffer is "nofile", so :w can't
-- overwrite the record with the rendered text.
function M.open(buf, path)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].swapfile = false

  local f = io.open(path, "rb")
  if not f then
    view.paint(buf, { "httpfly: could not read " .. path }, nil, nil, "text")
    return
  end
  local content = f:read("*a")
  f:close()

  local ok, record = pcall(vim.json.decode, content)
  local lines, truncations, highlights
  if ok and type(record) == "table" and record[FORMAT_KEY] then
    if type(record.command) ~= "string" then
      record.command = nil
    end
    lines, truncations, highlights = format.render_record(record)
  end
  if not lines then
    view.paint(buf, vim.split(content:gsub("\n$", ""), "\n", { plain = true }), nil, nil, "text")
    return
  end
  view.paint(buf, lines, truncations, highlights)
  view.bind_preview(buf)
end

return M
