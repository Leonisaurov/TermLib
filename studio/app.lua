-- TermLib Studio: a small IDE built exclusively on TermLib's public API.
-- Explorer, tabs, editor, search, themes, project switch, output panel and
-- luamake build/run integration.

local tui = require("termlib")
local highlighter = require("studio.highlighter")

local M = {}

local HELP = [[
# TermLib Studio

## Keys
- **F1** this help
- **F2 / Ctrl-S** save the current file
- **F3** build the project with luamake
- **F4** run the project with luamake
- **F5** search in the current editor
- **F6** cycle the theme
- **F7** change the project directory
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

  -- actions -----------------------------------------------------------------
  local open_file, save_current, run_luamake, open_search, cycle_theme,
    open_help, open_project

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
      on_change = function()
        local info = state.files[path]
        if info then
          info.dirty = true
          local tab = tabs.tabs[info.tab]
          if tab then tab.title = "● " .. name end
          tabs:invalidate()
        end
        refresh_status()
      end,
    }
    tabs:add_tab(name, editor)
    local index = #tabs.tabs
    state.files[path] = { editor = editor, tab = index, dirty = false, name = name }
    tabs:set_active(index)
    app:focus_widget(editor)
    refresh_status()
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
    local interpreter = (arg and arg[-1]) or os.getenv("LUA") or "lua"
    local cmd = "cd " .. tui.util.shell_quote(state.project) .. " && "
      .. tui.util.shell_quote(interpreter) .. " "
      .. tui.util.shell_quote(state.root .. "/bin/luamake") .. " " .. task
    output:set_value("$ " .. cmd .. "\n")
    local pipe = io.popen(cmd .. " 2>&1")
    local out = pipe and pipe:read("*a") or ""
    if pipe then pipe:close() end
    output:set_value("$ " .. cmd .. "\n" .. out)
    output_box.title = " Output - luamake " .. task .. " "
    app:invalidate()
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

  refresh_status = function()
    local editor = current_editor()
    local pos = editor and string.format("%d:%d", editor.cursor.line, editor.cursor.col) or "-"
    local path = current_path()
    local dirty = path and state.files[path].dirty and " (modified)" or ""
    status.text = string.format(" %s%s  ·  theme: %s  ·  %s  ·  TermLib Studio",
      state.project, dirty, THEMES[state.theme].name, pos)
    status:invalidate()
  end

  -- menu --------------------------------------------------------------------
  local function action(label, fn)
    menu_bar:add(tui.button{ text = label, on_click = fn })
  end
  action("Help F1", function() open_help() end)
  action("Save F2", function() save_current() end)
  action("Build F3", function() run_luamake("build") end)
  action("Run F4", function() run_luamake("run studio") end)
  action("Find F5", function() open_search() end)
  action("Theme F6", function() cycle_theme() end)
  action("Project F7", function() open_project() end)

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
      run_luamake("run studio")
    elseif event.key == "f5" then
      open_search()
    elseif event.key == "f6" then
      cycle_theme()
    elseif event.key == "f7" then
      open_project()
    elseif event.ctrl and event.key == "s" then
      save_current()
    elseif event.ctrl and event.key == "q" then
      app:quit()
    end
  end

  app:every(200, refresh_status)

  -- start -------------------------------------------------------------------
  app:set_root(root_box)
  local initial = tui.util.join(root_dir, "README.md")
  if not tui.util.exists(initial) then
    initial = tui.util.join(root_dir, "xmake.lua")
  end
  if tui.util.exists(initial) then open_file(initial) end
  refresh_status()
  app:run()
end

return M
