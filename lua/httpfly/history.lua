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
  local dir = M.dir(cwd)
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

-- paints the history file at `path` into buf, rendered as the result pane
-- shows it; a file that isn't a history record is shown as is
local function paint_file(buf, path)
  local f = io.open(path, "rb")
  if not f then
    view.paint(buf, { "httpfly: could not read " .. path }, nil, nil, "text")
    return
  end
  local content = f:read("*a")
  f:close()

  local ok, record = pcall(vim.json.decode, content)
  local lines, truncations, highlights, meta
  if ok and type(record) == "table" and record[FORMAT_KEY] then
    if type(record.command) ~= "string" then
      record.command = nil
    end
    lines, truncations, highlights, meta = format.render_record(record)
  end
  if not lines then
    view.paint(buf, vim.split(content:gsub("\n$", ""), "\n", { plain = true }), nil, nil, "text")
    return
  end
  view.paint(buf, lines, truncations, highlights, nil, meta)
  view.set_results(buf, record.results)
end

-- records which history entry buf shows: `path` (nil for a result that
-- wasn't saved, e.g. the raw fallback) in history directory `dir`. That's
-- where M.step() starts from.
function M.set_current(buf, dir, path)
  vim.b[buf].httpfly_history_dir = dir
  vim.b[buf].httpfly_history_path = path
end

-- the history directory of a send run with cwd `cwd`
function M.dir(cwd)
  return cwd .. "/.httpfly/history"
end

-- the sorted (oldest first) .httpfly file names in dir; .txt files from
-- older versions are skipped, they can't be rendered
local function list(dir)
  local names = {}
  if vim.fn.isdirectory(dir) == 0 then
    return names
  end
  for name, kind in vim.fs.dir(dir) do
    if kind == "file" and name:match(NAME_PATTERNS[1]) then
      table.insert(names, name)
    end
  end
  table.sort(names)
  return names
end

-- "20261216-161615-170788.httpfly" -> "2026-12-16 16:16:15"
local function label(name)
  local y, mo, d, h, mi, s = name:match("^(%d%d%d%d)(%d%d)(%d%d)%-(%d%d)(%d%d)(%d%d)")
  return string.format("%s-%s-%s %s:%s:%s", y, mo, d, h, mi, s)
end

-- moves buf to the next newer (delta > 0) or older (delta < 0) history
-- entry. The result pane re-renders in place; an opened history file
-- :edit-s its neighbour, so the window always shows a real file. From a
-- result that wasn't saved, "older" starts at the newest entry.
function M.step(buf, delta)
  local dir = vim.b[buf].httpfly_history_dir
  local current = vim.b[buf].httpfly_history_path
  local is_file = vim.api.nvim_buf_get_name(buf):match("%.httpfly$") ~= nil
  if is_file then
    current = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":p")
    dir = vim.fs.dirname(current)
  end
  if not dir then
    vim.notify("httpfly: no history for this result", vim.log.levels.INFO)
    return
  end

  local names = list(dir)
  local cur_name = current and vim.fs.basename(current)
  -- the target index: the nearest name past the current one in that
  -- direction (the current file may have been pruned meanwhile)
  local target
  if delta < 0 then
    for i = #names, 1, -1 do
      if not cur_name or names[i] < cur_name then
        target = i
        break
      end
    end
  else
    for i = 1, #names do
      if cur_name and names[i] > cur_name then
        target = i
        break
      end
    end
  end
  if not target then
    vim.notify("httpfly: no " .. (delta < 0 and "older" or "newer") .. " result in history", vim.log.levels.INFO)
    return
  end

  local path = dir .. "/" .. names[target]
  if is_file then
    vim.cmd.edit(vim.fn.fnameescape(path))
  else
    paint_file(buf, path)
    M.set_current(buf, dir, path)
  end
  vim.api.nvim_echo({ { string.format("httpfly history %d/%d: %s", target, #names, label(names[target])) } }, false, {})
end

-- whether dir holds any history entry M.step() can show
function M.has_entries(dir)
  return #list(dir) > 0
end

-- shows the newest entry of history directory `dir` in result-pane
-- buffer buf
function M.show_newest(buf, dir)
  M.set_current(buf, dir, nil)
  M.step(buf, -1)
end

-- binds the history keymaps (the history_prev_keymap/history_next_keymap
-- options; false turns one off) in a result buffer
function M.bind_keymaps(buf)
  local maps = {
    { config.options.history_prev_keymap, -1, "httpfly: show the previous (older) result" },
    { config.options.history_next_keymap, 1, "httpfly: show the next (newer) result" },
  }
  for _, m in ipairs(maps) do
    if m[1] and m[1] ~= "" then
      vim.keymap.set("n", m[1], function()
        M.step(buf, m[2])
      end, { buffer = buf, desc = m[3] })
    end
  end
end

-- the BufReadCmd handler for *.httpfly: reads the history record at
-- `path` into buf rendered as the result pane shows it. A file that isn't
-- a history record is shown as is. The buffer is "nofile", so :w can't
-- overwrite the record with the rendered text.
function M.open(buf, path)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].swapfile = false
  paint_file(buf, path)
  view.bind_keymaps(buf)
  M.bind_keymaps(buf)
end

return M
