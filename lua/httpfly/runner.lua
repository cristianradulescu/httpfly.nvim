local backend = require("httpfly.backend")
local config = require("httpfly.config")
local env = require("httpfly.env")
local format = require("httpfly.format")
local shared = require("httpfly.format.shared")
local history = require("httpfly.history")
local session = require("httpfly.session")
local view = require("httpfly.view")

local M = {}

local result_buf_name = "httpfly://result"

-- the send in flight, if any: { buf, cmd_str, proc, cancelled, done, total }.
-- Only one runs at a time -- a second :HttpSend/:HttpSendAll is refused
-- until it finishes or :HttpCancel stops it, so two httpfly processes
-- never race on the same .httpfly/state.json. `proc` is the current
-- vim.system() handle (run_many() replaces it per invocation).
local active

-- the decoded -json array of the last send that rendered: what :HttpExport
-- falls back to when no buffer shows a result
local last_result

-- opens (or reuses) the result split; focus stays in the window the send
-- was started from, whether or not the split had to be created
local function open_result_buf()
  local from_win = vim.api.nvim_get_current_win()
  local buf = vim.fn.bufnr(result_buf_name)
  local win
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_buf(w) == buf then
      win = w
      break
    end
  end

  if buf == -1 then
    vim.cmd("vsplit")
    win = vim.api.nvim_get_current_win()
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buf, result_buf_name)
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].swapfile = false
    vim.bo[buf].bufhidden = "hide"
    vim.api.nvim_win_set_buf(win, buf)
    vim.wo[win].number = false
    vim.wo[win].relativenumber = false
    vim.wo[win].spell = false
    require("httpfly.keys").bind_result(buf, { pane = true })
  elseif not win then
    vim.cmd("vsplit")
    win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, buf)
    vim.wo[win].number = false
    vim.wo[win].relativenumber = false
  end

  if vim.api.nvim_win_is_valid(from_win) then
    vim.api.nvim_set_current_win(from_win)
  end
  return buf
end

local function set_lines(buf, lines)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
end

-- quotes a command's args for copy-pasting into a POSIX shell
local function shell_quote(cmd)
  local parts = {}
  for _, arg in ipairs(cmd) do
    if arg:match("[^%w%-%.%_%/%:%@%%,]") then
      arg = "'" .. arg:gsub("'", "'\\''") .. "'"
    end
    table.insert(parts, arg)
  end
  return table.concat(parts, " ")
end

-- renders a result record ({ command, results, stderr, time }, see
-- format.render_record()) into the result buffer and saves it to history,
-- or, with no record (stdout wasn't JSON, e.g. httpfly crashed before
-- emitting any), shows the raw-output fallback instead; shared by run()
-- (one invocation) and run_many() (several invocations stitched into one
-- combined view, for "@download" -- see below)
local function present(buf, cwd, record, raw_fallback)
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end

  local lines, truncations, highlights, meta
  if record then
    record.time = os.time()
    lines, truncations, highlights, meta = format.render_record(record)
  end
  if not lines then
    view.paint(buf, raw_fallback, nil, nil, "text")
    history.set_current(buf, history.dir(cwd), nil)
    return
  end

  last_result = record.results
  local path = history.save(record, cwd)
  view.paint(buf, lines, truncations, highlights, nil, meta)
  view.set_results(buf, record.results)
  history.set_current(buf, history.dir(cwd), path)
end

local function raw_fallback_lines(cmd_str, stdout, stderr, code)
  local lines = { "Command: " .. cmd_str, "" }
  if stdout and #stdout > 0 then
    vim.list_extend(lines, vim.split(stdout, "\n"))
  end
  if code and code ~= 0 then
    table.insert(lines, "")
    table.insert(lines, "--- exit code: " .. code .. " ---")
    if stderr and #stderr > 0 then
      vim.list_extend(lines, vim.split(stderr, "\n"))
    end
  end
  return lines
end

local function finish(job)
  if active == job then
    active = nil
  end
end

-- what the result pane shows once :HttpCancel stopped a send, instead of
-- the raw fallback a killed process would otherwise produce. Not saved to
-- history: there's no result to keep.
local function present_cancelled(job)
  local buf = job.buf
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local lines = { "✘ Cancelled (:HttpCancel)" }
  if job.total > 1 then
    lines[1] = lines[1] .. string.format(" — %d of %d request(s) had finished", job.done, job.total)
  end
  vim.list_extend(lines, { "", "Command" })
  vim.list_extend(lines, vim.split(job.cmd_str, "\n", { plain = true }))
  view.paint(buf, lines, nil, { { 1, 0, -1, "DiagnosticWarn" }, { 3, 0, -1, "Statement" } }, "text")
  -- nothing was saved: "older" starts at the newest entry again
  history.set_current(buf, vim.b[buf].httpfly_history_dir, nil)
end

-- the "Running ..." placeholder shown while a send is in flight
local function present_running(buf, text)
  local lines = vim.split(text, "\n", { plain = true })
  vim.list_extend(lines, { "", "(:HttpCancel stops it)" })
  set_lines(buf, lines)
end

-- starts one httpfly invocation for `job`; on_exit(res) runs on the main
-- loop once it exits -- unless the job was cancelled meanwhile, in which
-- case present_cancelled() has already replaced the pane and the result is
-- dropped. If the process can't even be started, the job ends right here
-- with the error in the pane.
local function spawn(job, cmd, cwd, on_exit)
  local ok, proc = pcall(vim.system, cmd, { cwd = cwd, text = true }, function(res)
    vim.schedule(function()
      if not job.cancelled then
        on_exit(res)
      end
    end)
  end)
  if not ok then
    finish(job)
    vim.notify("httpfly: could not start the backend: " .. tostring(proc), vim.log.levels.ERROR)
    if vim.api.nvim_buf_is_valid(job.buf) then
      set_lines(job.buf, shared.split_lines("httpfly: could not start the backend: " .. tostring(proc)))
    end
    return
  end
  job.proc = proc
end

local function run(cmd, cwd)
  local buf = open_result_buf()
  local cmd_str = shell_quote(cmd)
  present_running(buf, "Running: " .. cmd_str)

  local job = { buf = buf, cmd_str = cmd_str, done = 0, total = 1 }
  active = job
  spawn(job, cmd, cwd, function(res)
    finish(job)
    local decoded = res.stdout and format.decode(res.stdout)
    local record = decoded and { command = cmd_str, results = decoded, stderr = res.stderr }
    present(buf, cwd, record, raw_fallback_lines(cmd_str, res.stdout, res.stderr, res.code))
  end)
end

-- runs several "httpfly run -name X ..." invocations, one per request, in
-- file order, and stitches their JSON results into one combined array
-- before rendering -- needed because httpfly's own "-download" flag only
-- ever applies to a single selected request (see build_cmds()/"@download"
-- below), so a file mixing download and non-download requests can't be
-- sent as one "httpfly run <file>" call the way M.send_all() normally
-- does. Sequential separate invocations still see each other's persisted
-- client.global state correctly (httpfly writes it through to disk
-- immediately, the same mechanism that already makes chaining work across
-- separate :HttpSend calls), so this is functionally equivalent to one
-- process for the whole file, just slower.
local function run_many(cmds, cwd)
  local buf = open_result_buf()
  local cmd_strs = {}
  for _, cmd in ipairs(cmds) do
    table.insert(cmd_strs, shell_quote(cmd))
  end
  local combined_cmd_str = table.concat(cmd_strs, "\n")
  present_running(buf, "Running " .. #cmds .. " request(s)...")

  -- one job for the whole chain, so :HttpCancel stops it from going on to
  -- the next invocation as well as killing the current one
  local job = { buf = buf, cmd_str = combined_cmd_str, done = 0, total = #cmds }
  active = job

  local combined = {}
  local raw_chunks = {}
  local stderr_chunks = {}
  local last_stderr, last_code

  local step
  step = function(i)
    if i > #cmds then
      finish(job)
      local record
      if #combined > 0 then
        record = { command = combined_cmd_str, results = combined, stderr = table.concat(stderr_chunks, "") }
      end
      local fallback = { "Command:", "" }
      vim.list_extend(fallback, vim.split(combined_cmd_str, "\n"))
      table.insert(fallback, "")
      vim.list_extend(fallback, raw_chunks)
      if last_code and last_code ~= 0 then
        table.insert(fallback, "")
        table.insert(fallback, "--- exit code: " .. last_code .. " ---")
        if last_stderr and #last_stderr > 0 then
          vim.list_extend(fallback, vim.split(last_stderr, "\n"))
        end
      end
      present(buf, cwd, record, fallback)
      return
    end

    spawn(job, cmds[i], cwd, function(res)
      job.done = i
      local stdout = res.stdout or ""
      vim.list_extend(raw_chunks, vim.split(stdout, "\n"))
      last_stderr, last_code = res.stderr, res.code
      if res.stderr and res.stderr ~= "" then
        table.insert(stderr_chunks, res.stderr)
      end
      local decoded = format.decode(stdout)
      if decoded then
        for _, item in ipairs(decoded) do
          table.insert(combined, item)
        end
      end
      step(i + 1)
    end)
  end

  step(1)
end

local function build_cmd(file, name_filter, download_path)
  local cmd = { backend.get_path(), "run", "-json" }

  local e = env.get(0)
  if e then
    vim.list_extend(cmd, { "-env", e })
  end
  if config.options.timeout then
    vim.list_extend(cmd, { "-timeout", tostring(config.options.timeout) })
  end
  if config.options.verbose then
    table.insert(cmd, "-v")
  end
  if download_path then
    vim.list_extend(cmd, { "-download", download_path })
  end
  if name_filter then
    vim.list_extend(cmd, { "-name", name_filter })
  end
  table.insert(cmd, file)

  return cmd
end

-- checked on every send rather than once at startup, so a `make build`
-- run mid-session is picked up immediately
local function ensure_binary()
  local path, err = backend.resolve()
  if not path then
    vim.notify("httpfly: " .. err, vim.log.levels.ERROR)
    return false
  end
  return true
end

local function require_file()
  local file = vim.api.nvim_buf_get_name(0)
  if file == "" then
    vim.notify("httpfly: buffer has no file", vim.log.levels.WARN)
    return nil
  end
  -- httpfly reads the file from disk, not the buffer, so an unsaved edit
  -- would otherwise silently send the stale on-disk version.
  if vim.bo.modified then
    vim.cmd("write")
  end
  return file
end

-- parses every request block in the buffer, mirroring httpfly's own
-- parser: the file is split on lines starting with "###" -- literally, no
-- leading whitespace allowed, matching httpfly's strings.HasPrefix -- with
-- the segment before the first one being the prelude, which never carries
-- a @name. Since httpfly v0.3.0, trailing text on that "###" line itself
-- is shorthand for the block's @name ("### GetUsers" is equivalent to a
-- bare "###" followed by "# @name GetUsers"), so that's checked first;
-- an explicit "# @name" line later in the same block (still mandatory if
-- the separator line carries no name) overrides it, matching httpfly's own
-- rule that the two must agree when both are present. For each block, this
-- also pulls out its request line's URL, including any indented
-- continuation lines (for a download filename guess),
-- and an "# @download" / "# @download some-name.ext" annotation if
-- present -- this plugin's own way of marking a request's response for
-- saving, since httpfly itself has no per-request annotation for that (its
-- "-download" is a plain "run" flag, not something a request declares --
-- see resolve_download_path() below), and whether it has "# @repeat" (only
-- to refuse combining it with "@download"). Blocks are returned in file
-- order.
local function parse_blocks(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)

  local boundaries = { { line = 0 } }
  for i, line in ipairs(lines) do
    local trailing = line:match("^###(.*)$")
    if trailing then
      trailing = vim.trim(trailing)
      table.insert(boundaries, { line = i, name = trailing ~= "" and trailing or nil })
    end
  end
  table.insert(boundaries, { line = #lines + 1 })

  local blocks = {}
  for idx = 1, #boundaries - 1 do
    local start_line = boundaries[idx].line + 1
    local end_line = boundaries[idx + 1].line - 1

    local name, url, download, repeats = boundaries[idx].name, nil, nil, false
    for i = start_line, end_line do
      local l = lines[i]
      if l then
        local n = l:match("^%s*#%s*@name%s+(.-)%s*$")
        if n and n ~= "" then
          name = n
        end
        if not url then
          local u = l:match("^%u+%s+(%S+)%s+HTTP/[%d%.]+%s*$") or l:match("^%u+%s+(%S+)%s*$")
          if u then
            -- Indented "/...", "?..." and "&..." lines right after the
            -- request line continue its URL (same rule as the backend's
            -- isURLContinuation); a PROTO may trail the last one.
            for j = i + 1, end_line do
              local cont = lines[j]:match("^%s+([/?&]%S*)")
              if not cont then
                break
              end
              u = u .. cont
            end
            url = u
          end
        end
        if l:match("^%s*#%s*@repeat%s") or l:match("^%s*#%s*@repeat$") then
          repeats = true
        end
        if download == nil then
          if l:match("^%s*#%s*@download%s*$") then
            download = true
          else
            local d = l:match("^%s*#%s*@download%s+(%S.-)%s*$")
            if d then
              download = d
            end
          end
        end
      end
    end

    table.insert(blocks, {
      start_line = start_line,
      end_line = end_line,
      name = name,
      url = url,
      download = download,
      repeats = repeats,
    })
  end

  return blocks
end

local function find_enclosing_block(bufnr, cursor_line)
  for _, b in ipairs(parse_blocks(bufnr)) do
    if cursor_line >= b.start_line and cursor_line <= b.end_line then
      return b
    end
  end
  return nil
end

-- last path segment of a URL (query/fragment stripped), for suggesting a
-- download filename when "@download" was given bare. httpfly's own
-- "-download" flag needs the destination path upfront, before the request
-- is even sent, so unlike a browser (or the old httpyac-backed version of
-- this plugin) there's no way to name the file from the *response*
-- (Content-Disposition, actual Content-Type) -- only the URL is available
-- at this point.
local function guess_filename(url)
  if not url then
    return "download"
  end
  local path = url:match("^[^?#]+") or url
  local name = path:match("([^/]+)$")
  if not name or name == "" then
    return "download"
  end
  return name
end

-- resolves a block's "@download" annotation (true, a filename, or nil) to
-- a full destination path under ".httpfly/downloads/" next to the .http
-- file, creating that directory if needed -- httpfly's own "-download"
-- does not create its target's parent directory for you (same as
-- "curl -o"), it just fails if it's missing.
local function resolve_download_path(block, cwd)
  if not block.download then
    return nil
  end
  local filename = block.download == true and guess_filename(block.url) or block.download
  local dir = cwd .. "/.httpfly/downloads"
  vim.fn.mkdir(dir, "p")
  return dir .. "/" .. filename
end

-- "# @download" saves to one file, which every "# @repeat" iteration
-- would overwrite; the backend refuses the combination too, but this says
-- so before anything is sent
local function refuse_download_with_repeat(blocks)
  for _, b in ipairs(blocks) do
    if b.download and b.repeats then
      vim.notify(
        string.format("httpfly: %s: @download can't be combined with @repeat", b.name or "request"),
        vim.log.levels.WARN
      )
      return true
    end
  end
  return false
end

-- one send at a time (see `active` above)
local function refuse_if_running()
  if not active then
    return false
  end
  vim.notify("httpfly: a send is still running; wait for it or stop it with :HttpCancel", vim.log.levels.WARN)
  return true
end

function M.send_current()
  if refuse_if_running() or not ensure_binary() then
    return
  end
  local file = require_file()
  if not file then
    return
  end
  local line = vim.api.nvim_win_get_cursor(0)[1]
  local block = find_enclosing_block(0, line)
  if not block or not block.name then
    vim.notify("httpfly: no request (@name) found under cursor", vim.log.levels.WARN)
    return
  end
  if refuse_download_with_repeat({ block }) then
    return
  end
  local cwd = env.resolve_cwd(0)
  local download_path = resolve_download_path(block, cwd)
  run(build_cmd(file, block.name, download_path), cwd)
end

function M.send_all()
  if refuse_if_running() or not ensure_binary() then
    return
  end
  local file = require_file()
  if not file then
    return
  end
  local cwd = env.resolve_cwd(0)
  local blocks = parse_blocks(0)
  if refuse_download_with_repeat(blocks) then
    return
  end

  local has_download = false
  for _, b in ipairs(blocks) do
    if b.name and b.download then
      has_download = true
      break
    end
  end

  if not has_download then
    run(build_cmd(file), cwd)
    return
  end

  -- at least one request wants its response saved -- "-download" only
  -- ever applies to a single selected request, so the whole file has to
  -- be sent as one invocation per request instead of httpfly's own
  -- multi-request "run <file>" (see run_many()'s comment)
  local cmds = {}
  for _, b in ipairs(blocks) do
    if b.name then
      table.insert(cmds, build_cmd(file, b.name, resolve_download_path(b, cwd)))
    end
  end
  run_many(cmds, cwd)
end

-- stops the send in flight: kills its httpfly process, keeps a run_many()
-- chain from starting its next invocation, and leaves a "cancelled"
-- message in the result pane. The pane and `active` are updated right
-- away rather than once the process has exited, so a new send can start
-- immediately.
-- :HttpHistory: opens the result pane on the newest saved result, without
-- sending anything, so [h/]h can browse from there. The history is the
-- current buffer's: a .http file's (from its env directory, like a send),
-- or the one the result pane / an opened history file already shows.
function M.show_history()
  if refuse_if_running() then
    return
  end
  local dir = vim.b.httpfly_history_dir
  local name = vim.api.nvim_buf_get_name(0)
  if not dir and name:match("%.httpfly$") then
    dir = vim.fs.dirname(vim.fn.fnamemodify(name, ":p"))
  end
  dir = dir or history.dir(env.resolve_cwd(0))
  if not history.has_entries(dir) then
    vim.notify("httpfly: no saved results in " .. vim.fn.fnamemodify(dir, ":~"), vim.log.levels.INFO)
    return
  end
  history.show_newest(open_result_buf(), dir)
end

function M.cancel()
  local job = active
  if not job then
    vim.notify("httpfly: nothing is running", vim.log.levels.INFO)
    return
  end
  job.cancelled = true
  finish(job)
  if job.proc then
    pcall(job.proc.kill, job.proc, "sigterm")
  end
  present_cancelled(job)
end

-- renders the last result as Markdown (for pasting into e.g. a ticket
-- comment), copies it to the clipboard register ("+", or the unnamed
-- register without a clipboard provider) and opens it in a scratch buffer
-- so it can be reviewed -- it carries the request headers, tokens included
-- -- or edited and yanked again
-- what :HttpExport exports: the result shown in the current buffer (the
-- result pane or an opened history file), else the one the result pane
-- shows -- which [h/]h may have moved to an earlier one -- else the last
-- send's
local function export_source()
  local results = view.results(vim.api.nvim_get_current_buf())
  if results then
    return results
  end
  local pane = vim.fn.bufnr(result_buf_name)
  if pane ~= -1 then
    results = view.results(pane)
  end
  return results or last_result
end

function M.export()
  local results = export_source()
  if not results then
    vim.notify("httpfly: no result to export yet; send a request first", vim.log.levels.WARN)
    return
  end
  local lines = format.render_markdown(results)
  local text = table.concat(lines, "\n") .. "\n"

  local reg = vim.fn.has("clipboard") == 1 and "+" or '"'
  local ok = pcall(vim.fn.setreg, reg, text, "l")
  if not ok and reg ~= '"' then
    reg = '"'
    vim.fn.setreg(reg, text, "l")
  end

  local name = "httpfly://export.md"
  local buf = vim.fn.bufnr(name)
  if buf == -1 then
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buf, name)
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].swapfile = false
    vim.bo[buf].bufhidden = "hide"
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = "markdown"

  local win = vim.fn.bufwinid(buf)
  if win == -1 then
    vim.cmd("tab sbuffer " .. buf)
  else
    vim.api.nvim_set_current_win(win)
  end

  vim.notify(
    string.format("httpfly: exported %d request(s) as Markdown to register %s", #results, reg),
    vim.log.levels.INFO
  )
end

function M.session_clear()
  local file = vim.api.nvim_buf_get_name(0)
  if file == "" then
    vim.notify("httpfly: buffer has no file", vim.log.levels.WARN)
    return
  end
  if session.clear(env.resolve_cwd(0)) then
    vim.notify("httpfly: session cleared", vim.log.levels.INFO)
  else
    vim.notify("httpfly: no session file to clear", vim.log.levels.INFO)
  end
end

return M
