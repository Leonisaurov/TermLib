-- Notes: a Markdown notes manager built only on TermLib's public API.
--
--   NOTES_DIR=~/notes lua main.lua
--
-- Notes live as *.md files in NOTES_DIR (default ./notes). The left pane
-- lists them, the right pane edits (indexed editor) and previews Markdown.
-- Shortcuts are configurable (NOTES_DIR/keybindings.lua) and plugins can be
-- dropped into NOTES_DIR/plugins/*.lua (a table with setup(context)).

local tui = require("termlib")

local notes_dir = os.getenv("NOTES_DIR") or "./notes"
local app = tui.app{ mouse = true }
local commands = tui.commands.new()
app:set_commands(commands)

local notes = {}       -- { { name = "file.md", path = "/dir/file.md" }, ... }
local current_path     -- path of the open note
local status_text = "ready"

local function shell(cmd)
  local pipe = io.popen(cmd)
  if not pipe then return "" end
  local out = pipe:read("*a")
  pipe:close()
  return out
end

local function dir_exists(path)
  local ok = os.execute("test -d " .. tui.util.shell_quote(path))
  return ok == true or ok == 0
end

if not dir_exists(notes_dir) then
  os.execute("mkdir -p " .. tui.util.shell_quote(notes_dir))
end

-- ---------------------------------------------------------------------------
-- widgets
-- ---------------------------------------------------------------------------

local title = tui.label{ text = " Notes ", style = "bold cyan" }
local status = tui.label{ text = status_text, text_align = "right", flex = 1 }
local header = tui.box{ direction = "row", height = 1 }
header:add(title)
header:add(status)

local list = tui.list{ items = {}, marker = "▸ ", on_select = function(item)
  if item then open_note(item.path) end
end }

local editor = tui.editor{
  show_numbers = true,
  wrap = true,
  on_change = function() status:set_text("modified") end,
}

local preview = tui.markdown{ text = "" }

local tabs = tui.tabs{
  tabs = {
    { title = "Edit", content = editor },
    { title = "Preview", content = preview },
  },
}

local left = tui.box{ title = "Notes", border = "rounded" }
left:add(list)

local right = tui.box{ title = "Document", border = "rounded" }
right:add(tabs)

local split = tui.splitpane{
  direction = "row",
  ratio = 0.3,
  min_size = 16,
  flex = 1,
  children = { left, right },
}
list.flex = 1
tabs.flex = 1

local footer = tui.label{
  text = " ^S save  ^N new  ^D delete  ^F search  ^P palette  F2 theme  ^Q quit ",
  style = "dim",
}

local root = tui.box{ direction = "column" }
root:add(header)
root:add(split)
root:add(footer)
app:set_root(root)

-- ---------------------------------------------------------------------------
-- notes
-- ---------------------------------------------------------------------------

local function sort_notes()
  table.sort(notes, function(a, b) return a.name < b.name end)
end

local function refresh_notes(keep_selection)
  local selected = keep_selection and list.selected or 1
  notes = {}
  for name in shell("ls -1 " .. tui.util.shell_quote(notes_dir) .. " 2>/dev/null"):gmatch("[^\n]+") do
    if name:match("%.md$") then
      notes[#notes + 1] = { name = name, path = notes_dir .. "/" .. name, text = name }
    end
  end
  sort_notes()
  local items = {}
  for i, note in ipairs(notes) do items[i] = note end
  list:set_items(items)
  if #notes > 0 then list:select(math.min(selected, #notes), false) end
  status:set_text(#notes .. " notes")
end

local function read_file(path)
  local file = io.open(path, "rb")
  if not file then return nil end
  local data = file:read("*a")
  file:close()
  return data
end

function open_note(path)
  local data = read_file(path)
  if not data then
    status:set_text("cannot open " .. path)
    return
  end
  current_path = path
  editor:set_text(data)
  preview:set_text(data)
  right.title = "Document - " .. path:match("[^/]+$")
  status:set_text(path)
  for index, note in ipairs(notes) do
    if note.path == path then list:select(index, false) end
  end
end

local function save_note()
  if not current_path then return end
  local ok, err = editor:save(current_path)
  if ok then
    preview:set_text(editor:text())
    status:set_text("saved " .. current_path:match("[^/]+$"))
  else
    status:set_text("save failed: " .. tostring(err))
  end
end

local function new_note()
  local name = os.date("note-%Y%m%d-%H%M%S") .. ".md"
  local path = notes_dir .. "/" .. name
  local file = assert(io.open(path, "w"))
  file:write("# New note\n\n")
  file:close()
  refresh_notes()
  open_note(path)
  tabs:set_active(1)
end

local function dialog_with_list(title_text, on_accept)
  local input = tui.input{ placeholder = "type to filter", height = 1 }
  local results = tui.list{ items = {} }
  local body = tui.box{ direction = "column", gap = 0 }
  body:add(input)
  body:add(results)
  local dialog = tui.dialog{
    title = title_text, content = body, width = 64, height = 16,
    buttons = { { text = "Open", on_click = function() on_accept(results.items[results.selected]) end },
                { text = "Cancel" } },
  }
  results.on_select = function(item)
    if item then
      on_accept(item)
      dialog:close()
    end
  end
  dialog:open(app)
  return dialog, input, results
end

local function open_search()
  local dialog, input, results = dialog_with_list("Search notes", function(item)
    if item then open_note(item.path) end
  end)
  input.on_submit = function()
    local item = results.items[results.selected]
    if item then
      open_note(item.path)
      dialog:close()
    end
  end
  local function update()
    local query = input:get_value()
    local found = {}
    if query ~= "" then
      for _, note in ipairs(notes) do
        local data = read_file(note.path) or ""
        if data:lower():find(query:lower(), 1, true) then found[#found + 1] = note end
      end
    end
    results:set_items(found)
  end
  input.on_change = update
  update()
end

local function open_palette()
  local _, input, results = dialog_with_list("Command palette", function(entry)
    if entry then commands:run(entry.command.name) end
  end)
  local function update()
    local entries = {}
    for _, command in ipairs(commands:palette(input:get_value())) do
      entries[#entries + 1] = {
        text = string.format("%-18s %s", command.name, command.description),
        command = command,
      }
    end
    results:set_items(entries)
  end
  input.on_change = update
  input.on_submit = function()
    local entry = results.items[results.selected]
    if entry then
      commands:run(entry.command.name)
      app:pop_layer()
    end
  end
  update()
end

local themes = {
  { name = "default", overrides = nil },
  { name = "ocean", overrides = { border = "blue", title = "bold cyan", list_selected = "bg:blue" } },
  { name = "forest", overrides = { border = "green", title = "bold green", list_selected = "bg:green" } },
}
local theme_index = 1
local function cycle_theme()
  theme_index = theme_index % #themes + 1
  app:set_theme(themes[theme_index].overrides)
  status:set_text("theme: " .. themes[theme_index].name)
end

-- ---------------------------------------------------------------------------
-- commands (configurable shortcuts)
-- ---------------------------------------------------------------------------

commands:register("save", { description = "Save the current note", keys = { "ctrl+s" }, run = save_note })
commands:register("new", { description = "Create a note", keys = { "ctrl+n" }, run = new_note })
commands:register("search", { description = "Search all notes", keys = { "ctrl+f" }, run = open_search })
commands:register("palette", { description = "Command palette", keys = { "ctrl+p" }, run = open_palette })
commands:register("theme", { description = "Next theme", keys = { "f2" }, run = cycle_theme })
commands:register("preview", { description = "Toggle editor / preview", keys = { "f3" }, run = function()
  tabs:set_active(tabs.active == 1 and 2 or 1)
end })
commands:register("delete", { description = "Delete the current note", keys = { "ctrl+d" }, run = function()
  if not current_path then return end
  local dialog
  dialog = tui.dialog{
    title = "Delete note",
    message = "Delete " .. current_path .. "?",
    buttons = {
      { text = "Delete", on_click = function()
        os.remove(current_path)
        current_path = nil
        editor:set_text("")
        preview:set_text("")
        refresh_notes()
        if #notes > 0 then open_note(notes[1].path) end
      end },
      { text = "Cancel" },
    },
  }
  dialog:open(app)
end })
commands:register("quit", { description = "Quit", keys = { "ctrl+q" }, run = function() app:quit() end })

-- User keybinding overrides: a table { ["ctrl+k"] = "palette" }.
local bindings_file = notes_dir .. "/keybindings.lua"
if io.open(bindings_file, "r") then
  local chunk = loadfile(bindings_file)
  local ok, overrides = pcall(chunk)
  if ok and type(overrides) == "table" then
    for chord, command in pairs(overrides) do
      commands:unbind(chord)
      commands:bind(chord, command)
    end
  end
end

-- Plugins: NOTES_DIR/plugins/*.lua returning { name, setup(context) }.
local plugin_dir = notes_dir .. "/plugins"
if dir_exists(plugin_dir) then
  for name in shell("ls -1 " .. tui.util.shell_quote(plugin_dir) .. "/*.lua 2>/dev/null"):gmatch("[^\n]+") do
    local chunk, err = loadfile(name)
    local ok, plugin = pcall(chunk)
    if ok and type(plugin) == "table" and type(plugin.setup) == "function" then
      local setup_ok, setup_err = pcall(plugin.setup, {
        app = app,
        commands = commands,
        editor = editor,
        notes_dir = notes_dir,
        register_command = function(n, spec) return commands:register(n, spec) end,
        set_status = function(text) status:set_text(text) end,
      })
      if not setup_ok then
        status:set_text("plugin failed: " .. tostring(setup_err))
      else
        status:set_text("plugin loaded: " .. (plugin.name or name))
      end
    else
      status:set_text("plugin error " .. tostring(name) .. ": " .. tostring(err or plugin))
    end
  end
end

-- ---------------------------------------------------------------------------
-- start
-- ---------------------------------------------------------------------------

refresh_notes()
if #notes > 0 then
  open_note(notes[1].path)
else
  editor:set_text("# Notes\n\nNo notes yet: press Ctrl-N to create one.\n")
  preview:set_text(editor:text())
end
app:run()
