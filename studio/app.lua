-- TermLib Studio: a small IDE built exclusively on TermLib's public API.
-- Explorer, tabs, editor, search, themes, project switch, output panel and
-- luamake build/run integration.

local tui = require("termlib")
local highlighter = require("studio.highlighter")
local git = require("studio.git")
local keys = require("studio.keys")
local buildstate = require("studio.buildstate")
local search = require("studio.search")
local diagnostics = require("studio.diagnostics")
local process = require("shared.process")

local M = {}

local HELP = [[
# TermLib Studio

## Keys
- **F1** this help
- **F2 / Ctrl-S** save the current file
- **Alt-C** copy the selection (or current line) with OSC 52 when the terminal allows it
- **F3** build the project with luamake
- **F4** run the project's default binary with luamake
- **F5** search in the current editor
- **Ctrl-F** global search across the project (Enter searches, Enter on a result opens it)
- **Ctrl-P** command palette (every action, including new-project, test, backend, symbols and the LOVE Native lifecycle)
- **Alt-O** symbols outline of the current file
- **Ctrl-T** target inspector
- **Ctrl-G** dependency graph
- **Ctrl-K** package manager (lockfile view)
- **F6** cycle the theme
- **F7** change the project directory
- **F8** cancel the running build
- **F9** diagnostics list (Enter opens the file at the line)
- **Shift-F9 / Alt-Shift-F9** next / previous diagnostic
- **Ctrl-Space** LSP completion
- **F10** LSP hover
- **F11** fold / unfold the block at the cursor
- **F12 / Shift-F12** LSP definition / references
- **Ctrl-R** restart the language server
- **Ctrl-B** bookmark the current line
- **Ctrl-N / Ctrl-Shift-N** next / previous bookmark
- **Ctrl-D** select the word / next occurrence (in the editor)
- **Ctrl-Shift-L** select every occurrence of the selection / word
- **Ctrl-Alt-Up/Down** add a cursor above / below
- **Alt-drag** rectangular selection
- **Ctrl-Q** quit (Ctrl-C also quits)

Keys can be rebound per project in `.luamake/studio.lua`
(`keys = { build = "f5" }`); the menu shows the effective actions.

## Navigation
Tab moves focus between the menu, explorer, tab bar, editor and output.
Paste uses the terminal's bracketed paste (or the terminal's own paste key);
copy sends OSC 52 only when `TERMLIB_OSC52=allow` (clipboard policy is deny by
default; see `termlib.caps`).
The explorer opens files with Enter, directories by entering them, and the
parent directory with Backspace.

## Panels
Drag the dividers with the mouse (or focus a divider and use the arrows) to
resize the explorer and the output panel.
]]

local THEMES = {
  { name = "default", theme = nil },
  {
    name = "solarized",
    theme = {
      border = "yellow", accent = "yellow", title_accent = "bold yellow",
      tab_active = "bold black on yellow", list_selected_focused = "bold black on yellow",
      button_focused = "bold black on yellow", tree_selected_focused = "bold black on yellow",
      table_selected_focused = "bold black on yellow",
    },
  },
  {
    name = "mono",
    theme = {
      border = "bright_black", accent = "white", tab_active = "bold reverse",
      button_focused = "bold reverse", list_selected_focused = "bold reverse",
      progress = "white", sparkline = "white", title_accent = "bold white",
    },
  },
}

local function read_file(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local data = f:read("*a")
  f:close()
  return data
end

local function write_file(path, data)
  local f, err = io.open(path, "wb")
  if not f then return false, err end
  f:write(data)
  f:close()
  return true
end

function M.run(root_dir, project_dir)
  local settings = require("studio.settings")
  local saved = settings.load(settings.path(project_dir or root_dir))
  local backend = require("studio.backend")
  local love_native = require("studio.love")
  -- Unsaved buffers survive a crash: recovered in memory, never written to
  -- disk without an explicit save.
  local drafts_mod = require("studio.drafts")
  local drafts_path = drafts_mod.path(project_dir or root_dir)
  local drafts = drafts_mod.load(drafts_path)
  local persist_drafts
  local app = tui.app({ mouse = true })
  local state = {
    root = root_dir,
    project = project_dir or root_dir,
    files = {},   -- path -> { editor, tab, dirty, name }
    theme = math.max(1, math.min(#THEMES, saved.theme or 1)),
    backend = backend.choice(saved.backend),
    lsp = {},             -- language -> client
    lsp_ready = {},       -- language -> initialized
    lsp_open = {},        -- path -> didOpen sent
    lsp_diagnostics = {}, -- path -> LSP diagnostics
    git = {               -- read-only git CLI state
      root = nil, branch = nil, count = 0, entries = {}, files = {},
      job = nil, pending = {},
    },
  }

  -- Drafts: modified buffers of open files are persisted (timer and exit) so
  -- a crash never loses them; saving or reloading a file clears its draft.
  local last_drafts
  persist_drafts = function()
    for path, info in pairs(state.files) do
      if info.dirty then drafts[path] = info.editor:text() end
    end
    local same = last_drafts ~= nil
    if same then
      for file, text in pairs(drafts) do
        if last_drafts[file] ~= text then same = false; break end
      end
      for file in pairs(last_drafts or {}) do
        if drafts[file] == nil then same = false; break end
      end
    end
    if same then return end
    drafts_mod.save(drafts, drafts_path)
    last_drafts = {}
    for file, text in pairs(drafts) do last_drafts[file] = text end
  end

  -- Optional language servers: used only when the binary is installed.
  local LSP_SERVERS = {
    lua = { command = { "lua-language-server" }, language = "lua" },
    c = { command = { "clangd" }, language = "c" },
    cpp = { command = { "clangd" }, language = "cpp" },
  }

  -- widgets -----------------------------------------------------------------
  local root_box = tui.box{ direction = "column" }
  local menu_bar = root_box:add(tui.box{ direction = "row", height = 1, gap = 1 })
  local main = root_box:add(tui.splitpane{ direction = "row",
    ratio = saved.layout.main or 0.28, min_size = 14, flex = 1 })
  local explorer_box = main:add(tui.box{ border = "rounded", title = " Files " })
  local explorer = explorer_box:add(tui.fileexplorer{ path = state.project, flex = 1 })
  local right = main:add(tui.splitpane{ direction = "column",
    ratio = saved.layout.right or 0.72, min_size = 3 })
  local tabs = right:add(tui.tabs{ flex = 1 })
  local output_box = right:add(tui.box{ border = "rounded", title = " Output " })
  local output = output_box:add(tui.textarea{
    readonly = true, flex = 1,
    value = "F3 builds, F4 runs, F1 shows help.",
  })
  local status = root_box:add(tui.label(""))

  -- state helpers -----------------------------------------------------------
  local function current_editor()
    local tab = tabs:active_tab()
    if tab and tab.page and tab.page.__name == "Editor" then return tab.page end
    return nil
  end

  local function current_path()
    local editor = current_editor()
    if not editor then return nil end
    for path, info in pairs(state.files) do
      if info.editor == editor then return path end
    end
    return nil
  end

  local refresh_status

  -- Cancel/kill a shared-process job and drop its temporary files. A bounded
  -- wait lets the OS report the status; cleanup is always idempotent.
  local function terminate_job(job, wait_ms)
    if not job then return end
    if job.state ~= "exited" then
      job:cancel()
      job:kill()
      if wait_ms and wait_ms > 0 then
        job:wait({ timeout_ms = wait_ms, interval = 0.02 })
      end
    end
    job:cleanup()
  end

  -- Parse "file:line: message" lines from build output.
  local function refresh_diagnostics(text)
    local entries = {}
    for line in ((text or "") .. "\n"):gmatch("(.-)\n") do
      local path, line_no, msg = line:match("^([^:%s]+):(%d+):%s*(.*)$")
      if path and line_no then
        entries[#entries + 1] = { path = path, line = tonumber(line_no), message = msg }
      end
    end
    state.diagnostics = entries
  end

  -- actions -----------------------------------------------------------------
  local open_file, save_current, run_luamake, cancel_build, open_search,
    open_global_search, cycle_theme, open_help, open_project, open_palette, open_diagnostics,
    open_targets, open_dependency_graph, open_packages
  local run_git, refresh_git, open_git_status, open_diff, open_history,
    reload_current, check_disk_changes, show_diff
  local lsp_for, lsp_did_open, lsp_did_change, lsp_poll, lsp_restart,
    open_completion, open_hover, open_definition, open_references, open_symbols,
    goto_position

  open_file = function(path)
    local existing = state.files[path]
    if existing then
      tabs:set_active(existing.tab)
      app:focus_widget(existing.editor)
      return
    end
    local content = read_file(path)
    if not content then
      output:set_value("cannot read " .. path)
      return
    end
    local name = tui.util.basename(path)
    local editor = tui.editor{
      text = content,
      show_numbers = true,
      highlight = path:match("%.lua$") and highlighter.lua or nil,
      on_change = function(value)
        local info = state.files[path]
        if info then
          info.dirty = true
          local tab = tabs.tabs[info.tab]
          if tab then tab.title = "● " .. name end
          tabs:invalidate()
        end
        if lsp_did_change then lsp_did_change(path, value) end
        refresh_status()
      end,
    }
    tabs:add_tab(name, editor)
    local index = #tabs.tabs
    state.files[path] = { editor = editor, tab = index, dirty = false, name = name }
    local recovered = drafts_mod.recovered(drafts, path, content)
    if recovered then
      editor:set_text(recovered, true)
      state.files[path].dirty = true
      if tabs.tabs[index] then tabs.tabs[index].title = "● " .. name end
      output:set_value("recovered unsaved changes of " .. path)
    end
    tabs:set_active(index)
    if lsp_did_open then lsp_did_open(path, content) end
    app:focus_widget(editor)
    refresh_status()
  end

  -- LSP (optional: only when the language server binary is installed) -------
  local function lsp_language(path)
    local ext = (path:match("%.(%w+)$") or ""):lower()
    if ext == "lua" then return "lua" end
    if ext == "c" or ext == "h" then return "c" end
    if ext == "cpp" or ext == "cc" or ext == "cxx" or ext == "hpp" or ext == "hxx" then return "cpp" end
    return nil
  end

  local function server_available(name)
    local ok = os.execute("command -v " .. name .. " >/dev/null 2>&1")
    return ok == true or ok == 0
  end

  local function lsp_ready(path)
    local language = lsp_language(path)
    if language and state.lsp_ready[language] then return state.lsp[language] end
    return nil
  end

  lsp_for = function(path)
    local language = lsp_language(path)
    if not language then return nil end
    if state.lsp[language] then return state.lsp[language] end
    local spec = LSP_SERVERS[language]
    if not server_available(spec.command[1]) then return nil end
    local client = tui.lsp.new{
      command = spec.command,
      rootdir = state.project,
      name = spec.command[1],
      on_diagnostic = function(uri, list)
        state.lsp_diagnostics[tui.lsp.path_from_uri(uri)] = list
        refresh_status()
        app:invalidate()
      end,
    }
    state.lsp[language] = client
    client:initialize(function(err)
      if err then
        output:set_value("LSP error (" .. spec.command[1] .. "): " .. tostring(err.message))
        return
      end
      state.lsp_ready[language] = true
      local opened = 0
      for path, info in pairs(state.files) do
        if lsp_language(path) == language then
          client:did_open(path, language, info.editor:text())
          state.lsp_open[path] = true
          opened = opened + 1
        end
      end
      output:set_value("LSP ready: " .. spec.command[1] .. " (" .. client.encoding
        .. " positions, " .. opened .. " documents)")
      refresh_status()
    end)
    return client
  end

  lsp_did_open = function(path, text)
    local client = lsp_for(path)
    if not client then return end
    if state.lsp_ready[lsp_language(path)] then
      client:did_open(path, lsp_language(path), text)
      state.lsp_open[path] = true
    end
  end

  lsp_did_change = function(path, text)
    local client = lsp_ready(path)
    if client and state.lsp_open[path] then client:did_change(path, text) end
  end

  lsp_poll = function()
    local changed = false
    for _, client in pairs(state.lsp) do
      if client:poll() > 0 then changed = true end
    end
    if changed then
      refresh_status()
      app:invalidate()
    end
  end

  lsp_restart = function()
    for language, client in pairs(state.lsp) do
      client:shutdown(1)
      state.lsp[language] = nil
      state.lsp_ready[language] = nil
    end
    for path in pairs(state.lsp_open) do state.lsp_open[path] = nil end
    state.lsp_diagnostics = {}
    local path = current_path()
    if path and state.files[path] then lsp_did_open(path, state.files[path].editor:text()) end
    output:set_value("language servers restarted")
  end

  goto_position = function(path, position)
    if not position then return end
    open_file(path)
    local editor = current_editor()
    if not editor then return end
    local line_no = (position.line or 0) + 1
    local line_text = editor:document():line(line_no) or ""
    local client = state.lsp[lsp_language(path) or ""]
    local byte = client and client:offset(line_text, 0, position.character or 0)
      or (position.character or 0)
    editor:goto_line(line_no, tui.unicode.len(line_text:sub(1, byte)) + 1)
    app:focus_widget(editor)
  end

  local function cursor_lsp_position()
    local editor, path = current_editor(), current_path()
    if not editor or not path then return nil end
    local client = lsp_ready(path)
    if not client then
      output:set_value("LSP not ready for " .. path)
      return nil
    end
    local line, character = client:position(editor:text(), editor:byte_offset())
    return client, path, line, character
  end

  local function insert_completion(text)
    local editor = current_editor()
    if not editor then return end
    editor:insert(text)
    app:focus_widget(editor)
  end

  open_completion = function()
    local client, path, line, character = cursor_lsp_position()
    if not client then return end
    local items, request_id = {}, nil
    local list = tui.list{ items = {}, flex = 1 }
    local dialog
    request_id = client:completion(path, line, character, function(err, result)
      if err or not result then
        output:set_value("completion: " .. tostring(err and err.message or "no result")
          .. " at " .. line .. ":" .. character)
        return
      end
      items = result.items or result
      local labels = {}
      for i, item in ipairs(items) do
        labels[i] = string.format("%-24s %s", item.label, tostring(item.detail or ""))
      end
      list:set_items(labels)
      app:invalidate()
    end)
    list.on_select = function(_, index)
      local item = items[index]
      if not item then return end
      local text = item.insertText or (item.textEdit and item.textEdit.newText) or item.label
      if dialog then dialog:close() end
      insert_completion(text)
    end
    dialog = tui.dialog{
      title = "Completion (" .. path:match("[^/]+$") .. ")", width = math.min(70, app.width - 4),
      height = math.min(16, app.height - 2), content = list,
      buttons = { { text = "Close" } },
      on_close = function() if request_id then client:cancel(request_id) end end,
    }
    dialog:open(app)
  end

  open_hover = function()
    local client, path, line, character = cursor_lsp_position()
    if not client then return end
    client:hover(path, line, character, function(err, result)
      local text = ""
      if result and result.contents then
        local contents = result.contents
        if type(contents) == "string" then
          text = contents
        elseif contents.value then
          text = contents.value
        elseif type(contents) == "table" then
          for _, part in ipairs(contents) do text = text .. tostring(part.value or part) .. "\n" end
        end
      end
      if text == "" then text = err and tostring(err.message) or "(no hover information)" end
      local dialog = tui.dialog{
        title = "Hover", width = math.min(70, app.width - 4),
        height = math.min(12, app.height - 2),
        content = tui.markdown{ text = text, flex = 1 },
        buttons = { { text = "Close" } },
      }
      dialog:open(app)
    end)
  end

  open_definition = function()
    local client, path, line, character = cursor_lsp_position()
    if not client then return end
    client:definition(path, line, character, function(err, result)
      local location = result
      if type(result) == "table" and result[1] then location = result[1] end
      if not location then
        output:set_value(err and tostring(err.message) or "no definition found")
        return
      end
      local target = tui.lsp.path_from_uri(location.uri or location.targetUri)
      local range = location.range or location.targetSelectionRange
      goto_position(target, range and range.start)
    end)
  end

  open_references = function()
    local client, path, line, character = cursor_lsp_position()
    if not client then return end
    client:references(path, line, character, function(err, result)
      local locations = result or {}
      if #locations == 0 then
        output:set_value(err and tostring(err.message) or "no references found")
        return
      end
      local items = {}
      for _, location in ipairs(locations) do
        items[#items + 1] = string.format("%s:%d",
          tui.lsp.path_from_uri(location.uri), location.range.start.line + 1)
      end
      local dialog
      local list = tui.list{ items = items, flex = 1 }
      list.on_select = function(_, index)
        local location = locations[index]
        if not location then return end
        if dialog then dialog:close() end
        goto_position(tui.lsp.path_from_uri(location.uri), location.range.start)
      end
      dialog = tui.dialog{
        title = "References (" .. #locations .. ")", width = math.min(70, app.width - 4),
        height = math.min(16, app.height - 2), content = list,
        buttons = { { text = "Close" } },
      }
      dialog:open(app)
    end)
  end

  -- Symbols of the current file (outline navigation): the server's document
  -- symbols, flattened with their nesting, jump to the symbol's line.
  open_symbols = function()
    local client, path = cursor_lsp_position()
    if not client then return end
    client:request("textDocument/documentSymbol", {
      textDocument = { uri = tui.lsp.uri(path) },
    }, function(err, result)
      local symbols = require("studio.symbols")
      local entries = symbols.flatten(result)
      if #entries == 0 then
        output:set_value(err and tostring(err.message) or "no symbols found")
        return
      end
      local items = {}
      for index, entry in ipairs(entries) do items[index] = symbols.label(entry) end
      local dialog
      local list = tui.list{ items = items, flex = 1 }
      list.on_select = function(_, index)
        local entry = entries[index]
        if not entry then return end
        if dialog then dialog:close() end
        goto_position(path, entry)
      end
      dialog = tui.dialog{
        title = "Symbols (" .. #entries .. ")", width = math.min(70, app.width - 4),
        height = math.min(18, app.height - 2), content = list,
        buttons = { { text = "Close" } },
      }
      dialog:open(app)
    end)
  end

  save_current = function()
    local path = current_path()
    if not path then return end
    local info = state.files[path]
    local ok, err = write_file(path, info.editor:text())
    if ok then
      info.dirty = false
      info.disk_changed = false
      drafts[path] = nil
      local tab = tabs.tabs[info.tab]
      if tab then tab.title = info.name end
      output:set_value("saved " .. path)
      refresh_git()
    else
      output:set_value("cannot save " .. path .. ": " .. tostring(err))
    end
    tabs:invalidate()
    refresh_status()
  end

  -- Clipboard copy through TermLib's OSC 52 capability (deny by default;
  -- the user opts in with TERMLIB_OSC52=allow). Paste is handled by the
  -- terminal's bracketed paste and the editor's on_paste handler.
  local function copy_current()
    local editor = current_editor()
    if not editor then
      output:set_value("nothing to copy: no editor focused")
      return
    end
    local text = editor:selected_text()
    if not text or text == "" then
      text = editor:document():line(editor.cursor.line) or ""
    end
    if text == "" then
      output:set_value("nothing to copy on this line")
      return
    end
    if app:copy(text) then
      output:set_value(string.format("copied %d bytes to the terminal clipboard (OSC 52)", #text))
    else
      output:set_value("clipboard unavailable: OSC 52 is disabled (set TERMLIB_OSC52=allow)")
    end
  end

  run_luamake = function(task)
    if state.job then
      output:set_value("a build is already running (F8 cancels it)")
      return
    end
    local extra = ""
    -- LOVE Native tasks use the native SDK/compiler; the conventional backend
    -- selection flags do not apply to them.
    if not tostring(task):match("^love ") then
      local flags, flag_err = backend.flags(state.backend, state.root)
      if not flags then
        output:set_value(flag_err)
        return
      end
      for _, flag in ipairs(flags) do extra = extra .. " " .. tui.util.shell_quote(flag) end
    end
    local interpreter = (arg and arg[-1]) or os.getenv("LUA") or "lua"
    local cmd = tui.util.shell_quote(interpreter) .. " "
      .. tui.util.shell_quote(state.root .. "/bin/luamake")
      .. " -P " .. tui.util.shell_quote(state.project) .. " " .. task .. extra
    local job = process.spawn(cmd)
    if not job then
      output:set_value("could not start luamake")
      return
    end
    state.job = job
    state.task = task
    state.job_started = os.time()
    state.job_cancelled = false
    state.job_text = nil
    output:set_value("$ " .. cmd .. "\n")
    output_box.title = buildstate.running_title(task, 0, 0, false)
    refresh_status()
    state.timer = app:every(80, function()
      if not state.job then return end
      local job_state, code = state.job:poll()
      local text = state.job:stdout() .. state.job:stderr()
      local elapsed = math.max(0, os.time() - (state.job_started or os.time()))
      if text ~= state.job_text then
        -- Rewriting the whole buffer every tick is wasteful for a long
        -- build: only touch the panel when the output really changed.
        state.job_text = text
        output:set_value("$ " .. cmd .. "\n" .. text)
      end
      local lines = buildstate.count_lines(text)
      if job_state == "exited" then
        local title, footer = buildstate.finished(task, code, state.job_cancelled, elapsed, lines)
        output:set_value("$ " .. cmd .. "\n" .. text .. footer)
        output_box.title = title
        refresh_diagnostics(text)
        state.job:cleanup()
        state.job = nil
        state.task = nil
        state.job_cancelled = false
        state.job_text = nil
        if state.timer then app:cancel(state.timer); state.timer = nil end
      else
        output_box.title = buildstate.running_title(task, elapsed, lines,
          state.job_cancelled == true)
      end
      refresh_status()
      app:invalidate()
    end)
  end

  cancel_build = function()
    if state.job then
      state.job_cancelled = true
      state.job:cancel()
      output_box.title = buildstate.running_title(state.task or "", 0, 0, true)
      refresh_status()
      app:invalidate()
    end
  end

  -- LuaNC is an explicit backend choice; it is never enabled silently.
  local function toggle_backend()
    local next_choice = backend.next(state.backend)
    if next_choice == "luanc" then
      local compiler, err = backend.find(state.root)
      if not compiler then
        output:set_value("LuaNC backend unavailable: " .. tostring(err))
        return
      end
    end
    state.backend = next_choice
    output:set_value("Lua backend: " .. state.backend
      .. (state.backend == "luanc" and " (the next build uses LuaNC)" or ""))
  end

  -- Git (read-only: status, diff, log, show through the real CLI) -----------
  run_git = function(args, on_done)
    local repo = state.git
    if repo.job then
      repo.pending[#repo.pending + 1] = { args = args, done = on_done }
      return
    end
    local job = process.spawn(git.command(state.project, args) .. " 2>&1")
    if not job then
      output:set_value("could not start git")
      if on_done then on_done(nil, 1) end
      return
    end
    repo.job = job
    local timer = app:every(40, function()
      local job_state, code = job:poll()
      if job_state ~= "exited" then return end
      local text = job:stdout() .. job:stderr()
      job:cleanup()
      repo.job = nil
      app:cancel(timer)
      if on_done then on_done(text, code) end
      local next_item = table.remove(repo.pending, 1)
      if next_item then run_git(next_item.args, next_item.done) end
      app:invalidate()
    end)
  end

  local function project_relative(path)
    local root_dir = state.git.root
    if not root_dir or root_dir == "" then return path end
    return path:gsub("^" .. root_dir:gsub("([^%w])", "%%%1") .. "/", "")
  end

  local function apply_git_titles()
    for path, info in pairs(state.files) do
      local tab = tabs.tabs[info.tab]
      if tab then
        local marker
        if info.dirty then
          marker = "● "
        elseif state.git.files[path] then
          marker = state.git.files[path] .. " "
        else
          marker = ""
        end
        tab.title = marker .. info.name
      end
    end
    tabs:invalidate()
  end

  refresh_git = function(callback)
    if state.git.root == "" then
      -- Known non-repository: never spawn a failing git status every timer tick.
      if callback then callback() end
      return
    end
    local function fetch_status()
      run_git("status --porcelain=v1 -b", function(text)
        if text then
          local parsed = git.parse_status(text)
          state.git.branch = parsed.branch
          state.git.entries = parsed.entries
          state.git.count = #parsed.entries
          state.git.files = {}
          for _, entry in ipairs(parsed.entries) do
            entry.absolute = (state.git.root ~= "" and state.git.root or state.project) .. "/" .. entry.path
            state.git.files[entry.absolute] = entry.code
          end
          apply_git_titles()
          refresh_status()
        end
        if callback then callback() end
      end)
    end
    if state.git.root == nil then
      run_git("rev-parse --show-toplevel", function(text, code)
        state.git.root = (code == 0 and text and text:gsub("%s+$", "")) or ""
        fetch_status()
      end)
    else
      fetch_status()
    end
  end

  show_diff = function(title, diff)
    local textarea = tui.textarea{ readonly = true, value = diff, flex = 1 }
    local function jump(backwards)
      local target = git.next_hunk(diff, textarea.cursor_line, backwards)
      if not target then return end
      textarea.cursor_line = target
      textarea.scroll = math.max(1, target - 2)
      textarea:invalidate()
    end
    local dialog = tui.dialog{
      title = title,
      width = math.min(100, math.max(40, app.width - 4)),
      height = math.min(24, math.max(8, app.height - 2)),
      content = textarea,
      buttons = {
        { text = "Prev change", close = false, on_click = function() jump(true) end },
        { text = "Next change", close = false, on_click = function() jump(false) end },
        { text = "Close" },
      },
    }
    dialog:open(app)
    return dialog
  end

  open_diff = function(path)
    if not path then return end
    local relative = project_relative(path)
    local code = state.git.files[path]
    local args
    if code == "??" then
      args = "diff --no-index -- /dev/null " .. git.quote(path)
    else
      args = "diff HEAD -- " .. git.quote(relative)
    end
    output:set_value("git diff " .. relative)
    run_git(args, function(text)
      local diff = text or ""
      if diff == "" then diff = "(no changes)\n" end
      show_diff("Diff " .. tui.util.basename(path), diff)
    end)
  end

  open_history = function(path)
    if not path then return end
    local relative = project_relative(path)
    run_git("log --oneline -n 30 -- " .. git.quote(relative), function(text)
      local commits = git.parse_log(text or "")
      if #commits == 0 then
        output:set_value("no commits for " .. relative)
        return
      end
      local items = {}
      for index, commit in ipairs(commits) do
        items[index] = commit.hash:sub(1, 8) .. "  " .. commit.subject
      end
      local list = tui.list{ items = items, flex = 1 }
      local dialog
      list.on_select = function(_, index)
        local commit = commits[index]
        if not commit then return end
        if dialog then dialog:close() end
        run_git("show --no-color --format=medium " .. commit.hash .. " -- " .. git.quote(relative),
          function(diff)
            show_diff("Commit " .. commit.hash:sub(1, 8), diff or "")
          end)
      end
      dialog = tui.dialog{
        title = "History " .. tui.util.basename(path),
        width = math.min(90, app.width - 4),
        height = math.min(18, app.height - 2),
        content = list,
        buttons = { { text = "Close" } },
      }
      dialog:open(app)
    end)
  end

  open_git_status = function()
    if state.git.root == "" then
      output:set_value("not a git repository: " .. state.project)
      return
    end
    local list
    local function items()
      local out = {}
      for _, entry in ipairs(state.git.entries) do out[#out + 1] = git.entry_label(entry) end
      if #out == 0 then out = { "(clean working tree)" } end
      return out
    end
    list = tui.list{ items = items(), flex = 1 }
    local dialog
    list.on_select = function(_, index)
      local entry = state.git.entries[index]
      if not entry then return end
      if dialog then dialog:close() end
      open_file(entry.absolute)
      open_diff(entry.absolute)
    end
    dialog = tui.dialog{
      title = "Git status (" .. (state.git.branch or "?") .. ")",
      width = math.min(90, app.width - 4),
      height = math.min(18, app.height - 2),
      content = list,
      buttons = {
        { text = "Refresh", close = false, on_click = function()
            refresh_git(function()
              list.items = items()
              list:invalidate()
            end)
          end },
        { text = "Close" },
      },
    }
    dialog:open(app)
    refresh_git(function()
      list.items = items()
      list:invalidate()
    end)
  end

  reload_current = function(force)
    local path = current_path()
    if not path then return end
    local info = state.files[path]
    local function do_reload()
      local content = read_file(path)
      if not content then
        output:set_value("cannot read " .. path)
        return
      end
      info.editor:set_text(content)
      info.dirty = false
      info.disk_changed = false
      drafts[path] = nil
      local tab = tabs.tabs[info.tab]
      if tab then tab.title = info.name end
      tabs:invalidate()
      refresh_status()
      output:set_value("reloaded " .. path)
    end
    if info.dirty and not force then
      local dialog = tui.dialog{
        title = "Reload",
        message = path .. " has unsaved changes. Discard them and reload?",
        buttons = {
          { text = "Reload", close = true, on_click = do_reload },
          { text = "Cancel" },
        },
      }
      dialog:open(app)
    else
      do_reload()
    end
  end

  check_disk_changes = function()
    local path = current_path()
    if not path then return end
    local info = state.files[path]
    if not info then return end
    local changed = info.editor:changed_on_disk(path)
    if changed ~= info.disk_changed then
      info.disk_changed = changed
      refresh_status()
    end
  end

  open_search = function()
    local search_input = tui.input{ placeholder = "find text..." }
    local dialog
    local function find(query)
      local editor = current_editor()
      if not editor or not query or query == "" then return end
      local line_no = 0
      for line in (editor:text() .. "\n"):gmatch("(.-)\n") do
        line_no = line_no + 1
        local start = line:find(query, 1, true)
        if start then
          local col = tui.unicode.len(line:sub(1, start - 1)) + 1
          local end_col = col + tui.unicode.len(query)
          editor:select_range(line_no, col, line_no, end_col)
          app:focus_widget(editor)
          output:set_value("found at " .. line_no .. ":" .. col)
          if dialog then dialog:close() end
          return
        end
      end
      output:set_value("not found: " .. query)
    end
    search_input.on_submit = find
    dialog = tui.dialog{
      title = "Search",
      width = 50,
      height = 5,
      content = search_input,
      buttons = {
        { text = "Find", close = false, on_click = function() find(search_input.value) end },
        { text = "Close" },
      },
    }
    dialog:open(app)
  end

  open_global_search = function()
    local search_input = tui.input{ placeholder = "search text in project..." }
    local results = {}
    local list = tui.list{ items = {}, flex = 1 }
    local dialog
    local scan -- { query, ignore_case, job, files, consumed, partial, index, timer, truncated }
    local last_query
    local ignore_case = false

    local function stop_scan()
      if not scan then return end
      if scan.timer then app:cancel(scan.timer) end
      if scan.job then terminate_job(scan.job, 0) end
      scan = nil
    end

    local function render()
      local items = {}
      for _, result in ipairs(results) do
        local rel = result.path:gsub("^" .. state.project:gsub("([^%w])", "%%%1") .. "/", "")
        items[#items + 1] = string.format("%s:%d  %s", rel, result.line,
          (result.text:gsub("^%s+", ""):sub(1, 72)))
      end
      list.items = items
      list:invalidate()
      if dialog then
        dialog.title = string.format("Global search - %d matches", #results)
          .. (scan and " (searching)" or "")
      end
    end

    -- One slice per timer tick: the file listing streams from a real job and
    -- a few files are scanned each time, so keys (Ctrl-Q included) are always
    -- processed. A synchronous walk here froze the UI for seconds.
    local function tick()
      if not scan then return end
      if scan.job then
        local job_state = scan.job:poll()
        local text = scan.job:stdout()
        local fresh = text:sub(scan.consumed + 1)
        scan.consumed = #text
        local data = scan.partial .. fresh
        for line in data:gmatch("([^\n]*)\n") do
          if line ~= "" then scan.files[#scan.files + 1] = line end
        end
        scan.partial = data:match("([^\n]*)$") or ""
        if job_state == "exited" then
          if scan.partial ~= "" then scan.files[#scan.files + 1] = scan.partial end
          scan.partial = ""
          scan.job:cleanup()
          scan.job = nil
        end
      end
      local budget = 12
      while budget > 0 and scan.index <= #scan.files and #results < search.LIMIT do
        local path = scan.files[scan.index]
        scan.index = scan.index + 1
        budget = budget - 1
        local handle = io.open(path, "rb")
        if handle then
          local data = handle:read("*a") or ""
          handle:close()
          -- skip binary and huge files
          if not data:find("\0", 1, true) and #data <= 2 * 1024 * 1024 then
            for _, match in ipairs(search.match_text(data, scan.query, scan.ignore_case,
              search.LIMIT - #results)) do
              results[#results + 1] = { path = path, line = match.line, text = match.text }
            end
          end
        end
      end
      if #results >= search.LIMIT then scan.truncated = true end
      render()
      if scan.truncated and scan.job then
        terminate_job(scan.job, 0)
        scan.job = nil
      end
      if not scan.job and (scan.truncated or scan.index > #scan.files) then
        app:cancel(scan.timer)
        output:set_value(search.summary(scan.query, #results, scan.truncated))
        local query, truncated = scan.query, scan.truncated
        scan = nil
        render()
        return
      end
      render()
    end

    local function run(query)
      stop_scan()
      last_query = query
      results = {}
      render()
      if not query or query == "" then return end
      local job = process.spawn("find " .. tui.util.shell_quote(state.project)
        .. " -type f -not -path '*/.git/*' -not -path '*/build/*' -not -path '*/.luamake/*' 2>/dev/null")
      if not job then
        output:set_value("could not start find")
        return
      end
      scan = { query = query, ignore_case = ignore_case, job = job, files = {}, consumed = 0,
        partial = "", index = 1, truncated = false }
      scan.timer = app:every(25, tick)
      output:set_value(string.format("searching %q...", query))
    end
    search_input.on_submit = run
    list.on_select = function(_, index)
      local result = results[index]
      if not result then return end
      stop_scan()
      if dialog then dialog:close() end
      open_file(result.path)
      local editor = current_editor()
      if editor then editor:goto_line(result.line, 1) end
    end
    -- After the list so Tab from the query goes straight to the results.
    local case_box = tui.checkbox{ label = "Ignore case", checked = false,
      on_toggle = function(checked)
        ignore_case = checked
        if last_query and last_query ~= "" then run(last_query) end
      end }
    local content = tui.box{ direction = "column" }
    content:add(search_input)
    content:add(list)
    content:add(case_box)
    dialog = tui.dialog{
      title = "Global search (Enter to search)",
      width = math.min(90, app.width - 4),
      height = math.min(18, app.height - 2),
      content = content,
      buttons = { { text = "Close" } },
      on_close = function() stop_scan() end,
    }
    dialog:open(app)
  end

  cycle_theme = function()
    state.theme = state.theme % #THEMES + 1
    app:set_theme(THEMES[state.theme].theme)
    refresh_status()
  end

  open_help = function()
    local dialog = tui.dialog{
      title = "Help",
      width = math.min(70, math.max(30, app.width - 4)),
      height = math.min(20, math.max(8, app.height - 2)),
      content = tui.markdown{ text = HELP, flex = 1 },
      buttons = { { text = "Close" } },
    }
    dialog:open(app)
  end

  local function switch_project(value)
    if not value or value == "" then return end
    state.project = value
    explorer:set_path(value)
    state.git.root = nil
    state.git.branch = nil
    state.git.entries = {}
    state.git.files = {}
    state.git.count = 0
    refresh_git()
    -- Servers are rooted at the project directory: restart them there.
    for language, client in pairs(state.lsp) do
      client:shutdown(1)
      state.lsp[language] = nil
      state.lsp_ready[language] = nil
    end
    for path in pairs(state.lsp_open) do state.lsp_open[path] = nil end
    state.lsp_diagnostics = {}
    refresh_status()
  end

  open_project = function()
    local path_input = tui.input{ value = state.project }
    local dialog
    local function apply(value)
      if not value or value == "" then return end
      switch_project(value)
      if dialog then dialog:close() end
    end
    path_input.on_submit = apply
    dialog = tui.dialog{
      title = "Project directory",
      width = 60,
      height = 5,
      content = path_input,
      buttons = {
        { text = "Open", close = false, on_click = function() apply(path_input.value) end },
        { text = "Cancel" },
      },
    }
    dialog:open(app)
  end

  -- LOVE Native lifecycle: create a project, configure engine/SDK, validate,
  -- build, run, cancel and package through the LuaMake LOVE tasks.
  local create_love_project = function()
    local dir_input = tui.input{
      value = tui.util.join(state.project, "love-game"),
      placeholder = "new project directory",
    }
    local name_input = tui.input{ value = "love-game", placeholder = "project name" }
    local content = tui.box{ direction = "column" }
    content:add(tui.label{ text = "Directory" })
    content:add(dir_input)
    content:add(tui.label{ text = "Name" })
    content:add(name_input)
    local dialog
    local function create()
      local dir = dir_input.value
      local name = name_input.value
      if not dir or dir == "" then return end
      local ok, result = pcall(love_native.create, dir, {
        name = (name and name ~= "") and name or nil,
        sdk = tui.util.join(state.root, "compiler/interop"),
      })
      if not ok then
        output:set_value("love init failed: " .. tostring(result))
        return
      end
      switch_project(dir)
      if dialog then dialog:close() end
      local main = tui.util.join(dir, "main.lua")
      if tui.util.exists(main) then open_file(main) end
      output:set_value("created LOVE Native project " .. dir .. " (files: "
        .. table.concat(result, ", ") .. "). Palette: love-configure, love-check, love-build, love-run, love-package.")
    end
    dialog = tui.dialog{
      title = "New LOVE Native project",
      width = 66, height = 9, content = content,
      buttons = {
        { text = "Create", close = false, on_click = create },
        { text = "Cancel" },
      },
    }
    dialog:open(app)
  end

  local create_lua_project = function()
    local dir_input = tui.input{
      value = tui.util.join(state.project, "app"),
      placeholder = "new project directory",
    }
    local name_input = tui.input{ value = "app", placeholder = "project name" }
    local content = tui.box{ direction = "column" }
    content:add(tui.label{ text = "Directory" })
    content:add(dir_input)
    content:add(tui.label{ text = "Name" })
    content:add(name_input)
    local dialog
    local function create()
      local dir = dir_input.value
      local name = name_input.value
      if not dir or dir == "" then return end
      local ok, result = pcall(require("luamake.templates").create, dir, {
        name = (name and name ~= "") and name or nil,
        template = "lua",
      })
      if not ok then
        output:set_value("project init failed: " .. tostring(result))
        return
      end
      switch_project(dir)
      if dialog then dialog:close() end
      local main = tui.util.join(dir, "main.lua")
      if tui.util.exists(main) then open_file(main) end
      output:set_value("created Lua project " .. dir .. " (files: "
        .. table.concat(result, ", ") .. "). F3 builds, F4 runs; palette: test.")
    end
    dialog = tui.dialog{
      title = "New Lua project",
      width = 66, height = 9, content = content,
      buttons = {
        { text = "Create", close = false, on_click = create },
        { text = "Cancel" },
      },
    }
    dialog:open(app)
  end

  local configure_love = function()
    local cfg = love_native.config(state.project)
    local engine_input = tui.input{ value = cfg.engine or "deps/love", placeholder = "engine source" }
    local sdk_input = tui.input{
      value = cfg.sdk or os.getenv("LUANC_INTEROP_DIR") or "compiler/interop",
      placeholder = "SDK tree or installed prefix",
    }
    local build_input = tui.input{ value = cfg.build_dir or "build/love", placeholder = "build dir" }
    local content = tui.box{ direction = "column" }
    content:add(tui.label{ text = "Engine source" }); content:add(engine_input)
    content:add(tui.label{ text = "SDK directory" }); content:add(sdk_input)
    content:add(tui.label{ text = "Build directory" }); content:add(build_input)
    local dialog
    local function apply()
      local ok, err = pcall(love_native.configure, state.project, {
        game = cfg.game or ".",
        engine = engine_input.value or "deps/love",
        sdk = sdk_input.value or "",
        build_dir = build_input.value or "build/love",
      })
      if not ok then
        output:set_value("love configure failed: " .. tostring(err))
        return
      end
      if dialog then dialog:close() end
      local xmake = tui.util.join(state.project, "xmake.lua")
      if state.files[xmake] and not state.files[xmake].dirty then reload_current() end
      output:set_value("configured LOVE Native framework in " .. xmake)
    end
    dialog = tui.dialog{
      title = "Configure LOVE Native (framework, engine, SDK)",
      width = 66, height = 11, content = content,
      buttons = {
        { text = "Apply", close = false, on_click = apply },
        { text = "Cancel" },
      },
    }
    dialog:open(app)
  end

  -- Command palette: one input, commands matched by prefix.
  local COMMANDS = {
    { name = "save", run = function() save_current() end },
    { name = "copy", run = function() copy_current() end },
    { name = "build", run = function()
        run_luamake(love_native.task(state.project, "build") or "build")
      end },
    { name = "run", run = function()
        run_luamake(love_native.task(state.project, "run") or "run")
      end },
    { name = "test", run = function() run_luamake("test") end },
    { name = "new-project", run = function() create_lua_project() end },
    { name = "stop", run = function() cancel_build() end },
    { name = "search", run = function() open_search() end },
    { name = "global-search", run = function() open_global_search() end },
    { name = "diagnostics", run = function() open_diagnostics() end },
    { name = "targets", run = function() open_targets() end },
    { name = "graph", run = function() open_dependency_graph() end },
    { name = "packages", run = function() open_packages() end },
    { name = "theme", run = function() cycle_theme() end },
    { name = "project", run = function() open_project() end },
    { name = "help", run = function() open_help() end },
    { name = "lsp-completion", run = function() open_completion() end },
    { name = "lsp-hover", run = function() open_hover() end },
    { name = "lsp-definition", run = function() open_definition() end },
    { name = "lsp-references", run = function() open_references() end },
    { name = "symbols", run = function() open_symbols() end },
    { name = "diagnostic-next", run = function() jump_diagnostic(1) end },
    { name = "diagnostic-prev", run = function() jump_diagnostic(-1) end },
    { name = "love-new", run = function() create_love_project() end },
    { name = "love-configure", run = function() configure_love() end },
    { name = "love-check", run = function() run_luamake("love check") end },
    { name = "love-build", run = function() run_luamake("love build") end },
    { name = "love-run", run = function() run_luamake("love run") end },
    { name = "love-package", run = function() run_luamake("love package") end },
    { name = "love-stop", run = function() cancel_build() end },
    { name = "lsp-restart", run = function() lsp_restart() end },
    { name = "luanc-backend", run = function() toggle_backend() end },
    { name = "git-status", run = function() open_git_status() end },
    { name = "git-diff", run = function()
        local path = current_path()
        if path then open_diff(path) end
      end },
    { name = "git-history", run = function()
        local path = current_path()
        if path then open_history(path) end
      end },
    { name = "reload", run = function() reload_current() end },
    { name = "quit", run = function() app:quit() end },
  }

  open_palette = function()
    local palette_input = tui.input{ placeholder = "command (save, build, run, stop, search, ...)" }
    local dialog
    palette_input.on_submit = function(value)
      local wanted = (value or ""):lower()
      for _, command in ipairs(COMMANDS) do
        if command.name:sub(1, #wanted) == wanted then
          if dialog then dialog:close() end
          command.run()
          return
        end
      end
      output:set_value("unknown command: " .. tostring(value))
    end
    dialog = tui.dialog{
      title = "Command palette",
      width = 60,
      height = 5,
      content = palette_input,
      buttons = { { text = "Close" } },
    }
    dialog:open(app)
  end

  -- Diagnostics: file:line: message lines from build output.
  open_diagnostics = function()
    local entries = diagnostics.collect(state.diagnostics, state.lsp_diagnostics)
    local texts = {}
    for _, diag in ipairs(entries) do texts[#texts + 1] = diagnostics.label(diag) end
    if #texts == 0 then
      output:set_value("no diagnostics yet (build or open a file with a language server)")
      return
    end
    local list = tui.list{ items = texts, flex = 1 }
    local dialog
    list.on_select = function(_, index)
      local diag = entries[index]
      if dialog then dialog:close() end
      open_file(diag.path)
      local editor = current_editor()
      if editor then editor:goto_line(diag.line, 1) end
    end
    dialog = tui.dialog{
      title = "Diagnostics (" .. #entries .. ")",
      width = math.min(90, app.width - 4),
      height = math.min(16, app.height - 2),
      content = list,
      buttons = { { text = "Close" } },
    }
    dialog:open(app)
  end

  -- Next/previous diagnostic without opening the list; wraps around.
  local function jump_diagnostic(direction)
    local entries = diagnostics.collect(state.diagnostics, state.lsp_diagnostics)
    if #entries == 0 then
      output:set_value("no diagnostics yet (build or open a file with a language server)")
      return
    end
    local editor = current_editor()
    local entry = diagnostics.neighbor(entries, current_path(),
      editor and editor.cursor.line or nil, direction)
    if not entry then return end
    open_file(entry.path)
    local target = current_editor()
    if target then target:goto_line(entry.line, 1) end
    output:set_value(string.format("diagnostic %d/%d: %s",
      diagnostics.index_of(entries, entry) or 1, #entries, diagnostics.label(entry)))
  end

  open_targets = function()
    local ok, project = pcall(function()
      return require("luamake.project").new(state.project, "xmake.lua"):load()
    end)
    if not ok then
      output:set_value("cannot load project: " .. tostring(project))
      return
    end
    local info = require("luamake.inspect")
    local names = info.target_names(project)
    local list = tui.list{ items = names, flex = 1 }
    list.on_select = function(_, index)
      local target = info.target(project, names[index])
      local lines = {
        "# Target " .. target.name,
        "",
        "- kind: **" .. tostring(target.kind) .. "**",
        "- output: `" .. tostring(target.output) .. "`",
        "- deps: " .. (#target.deps > 0 and table.concat(target.deps, ", ") or "(none)"),
        "- files: " .. #target.files,
        "- packages: " .. (#target.packages > 0 and table.concat((function()
          local out = {}
          for _, p in ipairs(target.packages) do out[#out + 1] = type(p) == "table" and p.name or tostring(p) end
          return out
        end)(), ", ") or "(none)"),
        "- defines: " .. (#target.defines > 0 and table.concat(target.defines, " ") or "(none)"),
        "- links: " .. (#target.links > 0 and table.concat(target.links, " ") or "(none)"),
      }
      local detail = tui.dialog{
        title = "Target inspector",
        width = math.min(80, app.width - 4),
        height = math.min(16, app.height - 2),
        content = tui.markdown{ text = table.concat(lines, "\n"), flex = 1 },
        buttons = { { text = "Close" } },
      }
      detail:open(app)
    end
    local dialog = tui.dialog{
      title = "Targets (" .. #names .. ")",
      width = math.min(70, app.width - 4),
      height = math.min(18, app.height - 2),
      content = list,
      buttons = { { text = "Close" } },
    }
    dialog:open(app)
  end

  open_dependency_graph = function()
    local ok, project = pcall(function()
      return require("luamake.project").new(state.project, "xmake.lua"):load()
    end)
    if not ok then
      output:set_value("cannot load project: " .. tostring(project))
      return
    end
    local tree = require("luamake.inspect").tree(project)
    local dialog = tui.dialog{
      title = "Dependency graph",
      width = math.min(80, app.width - 4),
      height = math.min(20, app.height - 2),
      content = tui.markdown{ text = "```\n" .. tree .. "\n```", flex = 1 },
      buttons = { { text = "Close" } },
    }
    dialog:open(app)
  end

  open_packages = function()
    local ok, project = pcall(function()
      return require("luamake.project").new(state.project, "xmake.lua"):load()
    end)
    if not ok then
      output:set_value("cannot load project: " .. tostring(project))
      return
    end
    local entries = require("luamake.inspect").packages(project)
    local items = {}
    for _, entry in ipairs(entries) do
      items[#items + 1] = string.format("%-20s %-10s %-8s %s", entry.name, entry.version,
        entry.installed and "installed" or "missing", entry.kind or "")
    end
    if #items == 0 then items = { "no packages in luamake.lock" } end
    local dialog
    dialog = tui.dialog{
      title = "Packages (luamake.lock)",
      width = math.min(80, app.width - 4),
      height = math.min(18, app.height - 2),
      content = tui.list{ items = items, flex = 1 },
      buttons = {
        { text = "Update", close = true, on_click = function() run_luamake("pkg update") end },
        { text = "Close" },
      },
    }
    dialog:open(app)
  end

  refresh_status = function()
    local editor = current_editor()
    local pos = editor and string.format("%d:%d", editor.cursor.line, editor.cursor.col) or "-"
    local path = current_path()
    local dirty = path and state.files[path].dirty and " (modified)" or ""
    local lsp_count = path and #(state.lsp_diagnostics[path] or {}) or 0
    local lsp_info = next(state.lsp_ready) and "  ·  LSP" or ""
    local git_info = ""
    if state.git.branch then
      git_info = string.format("  ·  git:%s %d changes", state.git.branch, state.git.count or 0)
    end
    local disk_info = path and state.files[path] and state.files[path].disk_changed
      and "  ·  [changed on disk]" or ""
    local build_info = ""
    if state.job then
      local elapsed = math.max(0, os.time() - (state.job_started or os.time()))
      local lines = buildstate.count_lines(state.job_text or "")
      build_info = string.format("  ·  %s %d%s", state.job_cancelled and "cancelling" or "building",
        elapsed, state.job_cancelled and "s" or ("s, " .. lines .. " lines"))
    end
    local text = string.format(" %s%s  ·  theme: %s  ·  %s%s  ·  %d diag%s%s%s  ·  TermLib Studio",
      state.project, dirty, THEMES[state.theme].name, pos, lsp_info, lsp_count, git_info, disk_info,
      build_info)
    if status.text ~= text then
      status.text = text
      status:invalidate()
    end
  end

  -- menu --------------------------------------------------------------------
  local function action(label, fn)
    menu_bar:add(tui.button{ text = label, on_click = fn })
  end
  action("Help F1", function() open_help() end)
  action("Save F2", function() save_current() end)
  action("Build F3", function()
    run_luamake(love_native.task(state.project, "build") or "build")
  end)
  action("Run F4", function()
    run_luamake(love_native.task(state.project, "run") or "run")
  end)
  action("Stop F8", function() cancel_build() end)
  action("Find F5", function() open_search() end)
  action("Theme F6", function() cycle_theme() end)
  action("Project F7", function() open_project() end)
  action("Diag F9", function() open_diagnostics() end)
  action("Git ^U", function() open_git_status() end)
  action("Cmd ^P", function() open_palette() end)

  -- wiring ------------------------------------------------------------------
  explorer.on_open = function(path) open_file(path) end
  explorer.on_change_dir = function() refresh_status() end

  -- Keybindings: one chord table, overridable per project in settings.keys.
  -- The focused widget sees the event first, so an editor binding (Ctrl+D is
  -- the next occurrence there) wins over a Studio one; Studio's diff moved to
  -- Ctrl+Shift+D for that reason. Chords are "ctrl+alt+shift+key".
  local DEFAULT_KEYS = {
    help = "f1",
    save = { "f2", "ctrl+s" },
    copy = "alt+c",
    build = "f3",
    run = "f4",
    find = "f5",
    theme = "f6",
    project = "f7",
    stop = "f8",
    diagnostics = "f9",
    -- Terminals cannot tell ctrl+shift+letter from ctrl+letter, and alt+F9 is
    -- not a reliable CSI modifier: use shift+F9 / alt+shift+F9 and alt+O.
    diagnostic_next = "shift+f9",
    diagnostic_prev = "alt+shift+f9",
    symbols = "alt+o",
    hover = "f10",
    fold = "f11",
    definition = "f12",
    references = "shift+f12",
    palette = "ctrl+p",
    global_search = "ctrl+f",
    targets = "ctrl+t",
    graph = "ctrl+g",
    packages = "ctrl+k",
    git_status = "ctrl+u",
    diff = "ctrl+shift+d",
    history = "ctrl+h",
    completion = "ctrl+space",
    lsp_restart = "ctrl+r",
    bookmark = "ctrl+b",
    bookmark_next = "ctrl+n",
    bookmark_prev = "ctrl+shift+n",
    select_all_occurrences = "ctrl+shift+l",
    quit = "ctrl+q",
  }
  local key_actions = {
    help = open_help,
    save = save_current,
    copy = copy_current,
    build = function()
      run_luamake(love_native.task(state.project, "build") or "build")
    end,
    run = function()
      run_luamake(love_native.task(state.project, "run") or "run")
    end,
    find = open_search,
    theme = cycle_theme,
    project = open_project,
    stop = cancel_build,
    diagnostics = open_diagnostics,
    diagnostic_next = function() jump_diagnostic(1) end,
    diagnostic_prev = function() jump_diagnostic(-1) end,
    symbols = open_symbols,
    hover = open_hover,
    fold = function()
      local editor = current_editor()
      if editor then
        editor:toggle_fold()
        refresh_status()
      end
    end,
    definition = open_definition,
    references = open_references,
    palette = open_palette,
    global_search = open_global_search,
    targets = open_targets,
    graph = open_dependency_graph,
    packages = open_packages,
    git_status = open_git_status,
    diff = function()
      local path = current_path()
      if path then open_diff(path) end
    end,
    history = function()
      local path = current_path()
      if path then open_history(path) end
    end,
    completion = open_completion,
    lsp_restart = lsp_restart,
    bookmark = function()
      local editor = current_editor()
      if editor then
        editor:toggle_bookmark()
        refresh_status()
      end
    end,
    bookmark_next = function()
      local editor = current_editor()
      if editor then
        editor:goto_bookmark(1)
        refresh_status()
      end
    end,
    bookmark_prev = function()
      local editor = current_editor()
      if editor then
        editor:goto_bookmark(-1)
        refresh_status()
      end
    end,
    select_all_occurrences = function()
      local editor = current_editor()
      if editor then
        editor:select_all_occurrences()
        refresh_status()
      end
    end,
    quit = function() app:quit() end,
  }
  local keymap = keys.configure(DEFAULT_KEYS, saved.keys, key_actions)
  app.on_key = function(event)
    local name = keys.action_for(keymap, event)
    local action = name and key_actions[name]
    if action then action() end
  end

  local function collect_session()
    local session = { theme = state.theme, active = tabs.active or 1, backend = state.backend,
      files = {}, cursors = {},
      folds = {}, bookmarks = {}, keys = saved.keys,
      layout = { main = main.ratio, right = right.ratio } }
    local ordered = {}
    for path, info in pairs(state.files) do
      ordered[#ordered + 1] = { tab = info.tab, path = path }
      session.cursors[path] = { info.editor.cursor.line, info.editor.cursor.col }
      local folds = {}
      for start, stop in pairs(info.editor.folds or {}) do folds[start] = stop end
      if next(folds) then session.folds[path] = folds end
      local marks = info.editor:bookmark_lines()
      if #marks > 0 then session.bookmarks[path] = marks end
    end
    table.sort(ordered, function(a, b) return a.tab < b.tab end)
    for _, item in ipairs(ordered) do session.files[#session.files + 1] = item.path end
    return session
  end
  local function save_session()
    settings.save(collect_session(), settings.path(state.project))
  end

  app:every(200, refresh_status)
  -- Unsaved buffers and the workspace state are persisted every few seconds,
  -- so a crash loses at most a few seconds of work and tabs, cursors, folds,
  -- bookmarks, layout and backend survive without a clean exit.
  app:every(5000, function() persist_drafts(); save_session() end)
  -- Git state and external file changes are polled in the background without
  -- blocking the UI; a non-repository is detected once and then skipped.
  app:every(5000, function() refresh_git() end)
  app:every(5000, function() check_disk_changes() end)
  -- LSP responses arrive asynchronously: poll without blocking the loop.
  app:every(100, function()
    if next(state.lsp) then lsp_poll() end
  end)
  app.on_quit = function()
    terminate_job(state.job, 200)
    state.job = nil
    terminate_job(state.git and state.git.job, 200)
    if state.git then state.git.job = nil end
    for _, client in pairs(state.lsp) do client:shutdown(1) end
  end

  -- start -------------------------------------------------------------------
  app:set_root(root_box)
  app:set_theme(THEMES[state.theme].theme)
  -- Restore the previous session (files that still exist) before falling back
  -- to the default file.
  local restored = false
  for _, path in ipairs(saved.files) do
    if tui.util.exists(path) then
      open_file(path)
      restored = true
    end
  end
  if restored then
    tabs:set_active(math.max(1, math.min(#tabs.tabs, saved.active or 1)))
    local tab = tabs:active_tab()
    if tab and tab.page then app:focus_widget(tab.page) end
    -- Restore folds after the files and before the cursor: a folded block is
    -- view state that belongs to its file, and goto_line never lands inside it.
    for path, folds in pairs(saved.folds or {}) do
      local info = state.files[path]
      if info then info.editor.folds = folds end
    end
    for path, lines in pairs(saved.bookmarks or {}) do
      local info = state.files[path]
      if info then
        for _, line in ipairs(lines) do info.editor.bookmarks[line] = true end
      end
    end
    for path, position in pairs(saved.cursors) do
      local info = state.files[path]
      if info then info.editor:goto_line(position[1], position[2]) end
    end
  else
    local initial = os.getenv("STUDIO_OPEN") or tui.util.join(state.project, "README.md")
    if not tui.util.exists(initial) then
      initial = tui.util.join(state.project, "xmake.lua")
    end
    if tui.util.exists(initial) then open_file(initial) end
  end
  refresh_status()
  refresh_git()
  local love_desc = love_native.describe(state.project)
  if love_desc then
    output:set_value(love_desc
      .. ". Palette: love-check, love-build, love-run, love-package, love-configure.")
  end
  app:run()

  -- keep the final unsaved buffers, then persist the session for the next start
  persist_drafts()
  save_session()
end

return M
