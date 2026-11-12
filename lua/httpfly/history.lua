local config = require("httpfly.config")

local M = {}

-- what save() names its files: <YYYYMMDD-HHMMSS-microseconds>.txt, which
-- sorts oldest-first by name. Pruning only ever touches files shaped like
-- this, never anything else someone put in the directory.
local NAME_PATTERN = "^%d%d%d%d%d%d%d%d%-%d%d%d%d%d%d%-%d%d%d%d%d%d%.txt$"

-- keeps only the newest `limit` history files in dir
local function prune(dir, limit)
  local names = {}
  for name, kind in vim.fs.dir(dir) do
    if kind == "file" and name:match(NAME_PATTERN) then
      table.insert(names, name)
    end
  end
  table.sort(names)
  for i = 1, #names - limit do
    os.remove(dir .. "/" .. names[i])
  end
end

-- writes the rendered result lines to a new file under
-- <cwd>/.httpfly/history/. A result can hold tokens (headers, bodies,
-- script output), so the file is created 0600 and a history directory
-- created here is 0700. With the history_limit option set, only the newest
-- that many files are kept afterwards; by default every file is kept.
function M.save(lines, cwd)
  local dir = cwd .. "/.httpfly/history"
  vim.fn.mkdir(dir, "p", tonumber("700", 8))

  local sec, usec = vim.uv.gettimeofday()
  local filename = os.date("%Y%m%d-%H%M%S", sec) .. string.format("-%06d", usec) .. ".txt"
  local path = dir .. "/" .. filename

  -- opened with the mode set at creation (not chmod-ed afterwards), so the
  -- content is never readable by others, not even briefly
  local fd, err = vim.uv.fs_open(path, "w", tonumber("600", 8))
  if not fd then
    vim.notify("httpfly: could not save history: " .. tostring(err), vim.log.levels.WARN)
    return nil
  end
  vim.uv.fs_write(fd, table.concat(lines, "\n") .. "\n")
  vim.uv.fs_close(fd)

  local limit = config.options.history_limit
  if type(limit) == "number" and limit >= 0 then
    prune(dir, math.floor(limit))
  end
  return path
end

return M
