-- TermLib Studio: a small IDE built exclusively on TermLib's public API.
-- Explorer, tabs, editor, search, themes, project switch, output panel and
-- luamake build/run integration.

local tui = require("termlib")
local highlighter = require("studio.highlighter")
local process = require("shared.process")

local M = {}

local HELP = [[
# TermLib Studio

## Keys
- **F1** this help
- **F2 / Ctrl-S** save the current file
- **F3** build the project with luamake
- **F4** run the project with luamake
- **F5** search in the current editor
- **Ctrl-F** global search across the project (Enter searches, Enter on a result opens it)
- **Ctrl-T** target inspector
- **Ctrl-G** dependency graph
- **Ctrl-K** package manager (lockfile view)
- **F6** cycle the theme
- **F7** change the project directory
- **Ctrl-Space** LSP completion
- **F10** LSP hover
- **F12 / Shift-F12** LSP definition / references
- **Ctrl-R** restart the language server
- **Ctrl-Q** quit (Ctrl-C also quits)

## Navigation
Tab moves focus between the menu, explorer, tab bar, editor and output.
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

function M.run(root_dir)
  local app = tui.app({ mouse = true })
  local state = {
    root = root_dir,
    project = root_dir,
    files = {},   -- path -> { editor, tab, dirty, name }
    theme = 1,
    lsp = {},             -- language -> client
    lsp_ready = {},       -- language -> initialized
    lsp_open = {},        -- path -> didOpen sent
    lsp_diagnostics = {}, -- path -> LSP diagnostics
  }

  -- Optional language servers: used only when the binary is installed.
  local LSP_SERVERS = {
    lua = { command = { "lua-language-server" }, language = "lua" },
    c = { command = { "clangd" }, language = "c" },
    cpp = { command = { "clangd" }, language = "cpp" },
  }

  -- widgets -----------------------------------------------------------------
  local root_box = tui.box{ direction = "column" }
  local menu_bar = root_box:add(tui.box{ direction = "row", height = 1, gap = 1 })
  local main = root_box:add(tui.splitpane{ direction = "row", ratio = 0.28, min_size = 14, flex = 1 })
  local explorer_box = main:add(tui.box{ border = "rounded", title = " Files " })
  local explorer = explorer_box:add(tui.fileexplorer{ path = root_dir, flex = 1 })
  local right = main:add(tui.splitpane{ direction = "column", ratio = 0.72, min_size = 3 })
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
  local lsp_for, lsp_did_open, lsp_did_change, lsp_poll, lsp_restart,
    open_completion, open_hover, open_definition, open_references, goto_position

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

  save_current = function()
    local path = current_path()
    if not path then return end
    local info = state.files[path]
    local ok, err = write_file(path, info.editor:text())
    if ok then
      info.dirty = false
      local tab = tabs.tabs[info.tab]
      if tab then tab.title = info.name end
      output:set_value("saved " .. path)
    else
      output:set_value("cannot save " .. path .. ": " .. tostring(err))
    end
    tabs:invalidate()
    refresh_status()
  end

  run_luamake = function(task)
    if state.job then
      output:set_value("a build is already running (F8 cancels it)")
      return
    end
    local interpreter = (arg and arg[-1]) or os.getenv("LUA") or "lua"
    local cmd = tui.util.shell_quote(interpreter) .. " "
      .. tui.util.shell_quote(state.root .. "/bin/luamake")
      .. " -P " .. tui.util.shell_quote(state.project) .. " " .. task
    local job = process.spawn(cmd)
    if not job then
      output:set_value("could not start luamake")
      return
    end
    state.job = job
    state.task = task
    output:set_value("$ " .. cmd .. "\n")
    output_box.title = " Output - luamake " .. task .. " (running, F8 cancels) "
    state.timer = app:every(80, function()
      if not state.job then return end
      local job_state, code = state.job:poll()
      output:set_value("$ " .. cmd .. "\n" .. state.job:stdout() .. state.job:stderr())
      if job_state == "exited" then
        local text = state.job:stdout() .. state.job:stderr()
        output:set_value("$ " .. cmd .. "\n" .. text
          .. string.format("\n[luamake %s finished with exit code %s]", state.task, tostring(code)))
        output_box.title = " Output - luamake " .. state.task
          .. " (exit " .. tostring(code) .. ") "
        refresh_diagnostics(text)
        state.job:cleanup()
        state.job = nil
        if state.timer then app:cancel(state.timer); state.timer = nil end
      end
      app:invalidate()
    end)
  end

  cancel_build = function()
    if state.job then
      state.job:cancel()
      output_box.title = " Output - cancelling..."
      app:invalidate()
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
    local function run(query)
      results = {}
      if not query or query == "" then return end
      local pipe = io.popen("find " .. tui.util.shell_quote(state.project)
        .. " -type f -not -path '*/.git/*' -not -path '*/build/*' -not -path '*/.luamake/*' 2>/dev/null")
      local files = {}
      if pipe then
        for line in pipe:lines() do files[#files + 1] = line end
        pipe:close()
      end
      table.sort(files)
      for _, path in ipairs(files) do
        local f = io.open(path, "rb")
        if f then
          local data = f:read("*a") or ""
          f:close()
          -- skip binary and huge files
          if not data:find("\0", 1, true) and #data <= 2 * 1024 * 1024 then
            local line_no = 0
            for line in (data .. "\n"):gmatch("(.-)\n") do
              line_no = line_no + 1
              if line:find(query, 1, true) then
                results[#results + 1] = { path = path, line = line_no, text = line }
                if #results >= 300 then break end
              end
            end
          end
        end
        if #results >= 300 then break end
      end
      local items = {}
      for _, result in ipairs(results) do
        local rel = result.path:gsub("^" .. state.project:gsub("([^%w])", "%%%1") .. "/", "")
        items[#items + 1] = string.format("%s:%d  %s", rel, result.line,
          (result.text:gsub("^%s+", ""):sub(1, 72)))
      end
      list.items = items
      list:invalidate()
      output:set_value(string.format("%d matches for %q", #results, query))
    end
    search_input.on_submit = run
    list.on_select = function(_, index)
      local result = results[index]
      if not result then return end
      if dialog then dialog:close() end
      open_file(result.path)
      local editor = current_editor()
      if editor then editor:goto_line(result.line, 1) end
    end
    local content = tui.box{ direction = "column" }
    content:add(search_input)
    content:add(list)
    dialog = tui.dialog{
      title = "Global search (Enter to search)",
      width = math.min(90, app.width - 4),
      height = math.min(18, app.height - 2),
      content = content,
      buttons = { { text = "Close" } },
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

  open_project = function()
    local path_input = tui.input{ value = state.project }
    local dialog
    local function apply(value)
      if not value or value == "" then return end
      state.project = value
      explorer:set_path(value)
      -- Servers are rooted at the project directory: restart them there.
      for language, client in pairs(state.lsp) do
        client:shutdown(1)
        state.lsp[language] = nil
        state.lsp_ready[language] = nil
      end
      for path in pairs(state.lsp_open) do state.lsp_open[path] = nil end
      state.lsp_diagnostics = {}
      if dialog then dialog:close() end
      refresh_status()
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

  -- Command palette: one input, commands matched by prefix.
  local COMMANDS = {
    { name = "save", run = function() save_current() end },
    { name = "build", run = function() run_luamake("build") end },
    { name = "run", run = function() run_luamake("run hello") end },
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
    { name = "lsp-restart", run = function() lsp_restart() end },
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
    local entries = {}
    for _, diag in ipairs(state.diagnostics or {}) do
      entries[#entries + 1] = { path = diag.path, line = diag.line, message = diag.message }
    end
    local severities = { "error", "warning", "info", "hint" }
    for path, list in pairs(state.lsp_diagnostics or {}) do
      for _, diag in ipairs(list) do
        entries[#entries + 1] = {
          path = path,
          line = diag.range.start.line + 1,
          message = (severities[diag.severity or 1] or "error") .. ": " .. tostring(diag.message),
        }
      end
    end
    table.sort(entries, function(a, b)
      if a.path ~= b.path then return a.path < b.path end
      return a.line < b.line
    end)
    local texts = {}
    for _, diag in ipairs(entries) do
      texts[#texts + 1] = string.format("%s:%d  %s", diag.path, diag.line, diag.message)
    end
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
      title = "Diagnostics",
      width = math.min(90, app.width - 4),
      height = math.min(16, app.height - 2),
      content = list,
      buttons = { { text = "Close" } },
    }
    dialog:open(app)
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
    status.text = string.format(" %s%s  ·  theme: %s  ·  %s%s  ·  %d diag  ·  TermLib Studio",
      state.project, dirty, THEMES[state.theme].name, pos, lsp_info, lsp_count)
    status:invalidate()
  end

  -- menu --------------------------------------------------------------------
  local function action(label, fn)
    menu_bar:add(tui.button{ text = label, on_click = fn })
  end
  action("Help F1", function() open_help() end)
  action("Save F2", function() save_current() end)
  action("Build F3", function() run_luamake("build") end)
  action("Run F4", function() run_luamake("run hello") end)
  action("Stop F8", function() cancel_build() end)
  action("Find F5", function() open_search() end)
  action("Theme F6", function() cycle_theme() end)
  action("Project F7", function() open_project() end)
  action("Diag F9", function() open_diagnostics() end)
  action("Cmd ^P", function() open_palette() end)

  -- wiring ------------------------------------------------------------------
  explorer.on_open = function(path) open_file(path) end
  explorer.on_change_dir = function() refresh_status() end

  app.on_key = function(event)
    if event.key == "f1" then
      open_help()
    elseif event.key == "f2" then
      save_current()
    elseif event.key == "f3" then
      run_luamake("build")
    elseif event.key == "f4" then
      run_luamake("run hello")
    elseif event.key == "f5" then
      open_search()
    elseif event.key == "f6" then
      cycle_theme()
    elseif event.key == "f7" then
      open_project()
    elseif event.key == "f8" then
      cancel_build()
    elseif event.key == "f9" then
      open_diagnostics()
    elseif event.ctrl and event.key == "p" then
      open_palette()
    elseif event.ctrl and event.key == "f" then
      open_global_search()
    elseif event.ctrl and event.key == "t" then
      open_targets()
    elseif event.ctrl and event.key == "g" then
      open_dependency_graph()
    elseif event.ctrl and event.key == "k" then
      open_packages()
    elseif event.ctrl and event.key == "s" then
      save_current()
    elseif event.ctrl and event.key == "space" then
      open_completion()
    elseif event.key == "f10" then
      open_hover()
    elseif event.key == "f12" then
      if event.shift then open_references() else open_definition() end
    elseif event.ctrl and event.key == "r" then
      lsp_restart()
    elseif event.ctrl and event.key == "q" then
      app:quit()
    end
  end

  app:every(200, refresh_status)
  -- LSP responses arrive asynchronously: poll without blocking the loop.
  app:every(100, function()
    if next(state.lsp) then lsp_poll() end
  end)
  app.on_quit = function()
    for _, client in pairs(state.lsp) do client:shutdown(1) end
  end

  -- start -------------------------------------------------------------------
  app:set_root(root_box)
  local initial = os.getenv("STUDIO_OPEN") or tui.util.join(root_dir, "README.md")
  if not tui.util.exists(initial) then
    initial = tui.util.join(root_dir, "xmake.lua")
  end
  if tui.util.exists(initial) then open_file(initial) end
  refresh_status()
  app:run()
end

return M
