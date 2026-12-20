-- Tests for the second-generation widgets.
local t = require("harness")
local tui = require("termlib")

local function key(k, extra)
  local ev = { type = "key", key = k }
  if extra then for kk, vv in pairs(extra) do ev[kk] = vv end end
  return ev
end

t.describe("tabs", function()
  t.it("switches pages and keeps only the active one visible", function()
    local one = tui.label("one")
    local two = tui.label("two")
    local tabs = tui.tabs{ tabs = {
      { title = "A", content = one },
      { title = "B", content = two },
    } }
    tabs:layout{ x = 1, y = 1, w = 20, h = 5 }
    t.ok(one.visible)
    t.not_ok(two.visible)
    tabs:on_key(key("right"))
    t.eq(tabs.active, 2)
    t.not_ok(one.visible)
    t.ok(two.visible)
    tabs:on_key(key("left"))
    t.eq(tabs.active, 1)
  end)

  t.it("draws the tab bar and active page", function()
    local tabs = tui.tabs{ tabs = {
      { title = "One", content = tui.label("page one") },
      { title = "Two", content = tui.label("page two") },
    } }
    tabs:layout{ x = 1, y = 1, w = 30, h = 4 }
    local s = tui.screen.new(30, 4)
    tabs:draw(s)
    local text = s:to_string()
    t.contains(text, "One")
    t.contains(text, "page one")
    t.not_contains(text, "page two")
  end)
end)

t.describe("tree view", function()
  local nodes = {
    { text = "root", expanded = true, children = {
      { text = "child 1" },
      { text = "child 2", children = { { text = "grand" } } },
    } },
    { text = "other" },
  }

  t.it("flattens expanded nodes", function()
    local tree = tui.treeview{ nodes = nodes }
    t.eq(#tree.rows, 4)
  end)

  t.it("expands and collapses with the keyboard", function()
    local tree = tui.treeview{ nodes = nodes }
    tree.selected = 3 -- child 2 (has a children table)
    tree:on_key(key("right"))
    t.eq(#tree.rows, 5)
    tree:on_key(key("left"))
    t.eq(#tree.rows, 4)
  end)

  t.it("registers selection callbacks", function()
    local selected
    local tree = tui.treeview{ nodes = nodes, on_select = function(node) selected = node.text end }
    tree:on_key(key("down"))
    tree:on_key(key("enter"))
    t.eq(selected, "child 1")
  end)
end)

t.describe("radio", function()
  t.it("moves and reports changes", function()
    local changed
    local radio = tui.radio{
      items = { "one", "two", "three" },
      on_change = function(value) changed = value end,
    }
    radio:on_key(key("down"))
    t.eq(radio.selected, 2)
    t.eq(changed, "two")
    radio:on_key(key("up"))
    t.eq(radio.selected, 1)
    radio:on_key(key("up")) -- wraps
    t.eq(radio.selected, 3)
    t.eq(radio:value(), "three")
  end)
end)

t.describe("slider", function()
  t.it("steps with the keyboard", function()
    local changed
    local slider = tui.slider{ min = 0, max = 10, value = 5, on_change = function(v) changed = v end }
    slider:on_key(key("right"))
    t.eq(slider.value, 6)
    t.eq(changed, 6)
    slider:on_key(key("end"))
    t.eq(slider.value, 10)
    slider:on_key(key("home"))
    t.eq(slider.value, 0)
  end)

  t.it("clamps and snaps to the step", function()
    local slider = tui.slider{ min = 0, max = 10, step = 2, value = 5 }
    t.eq(slider.value, 6) -- snapped in init
    slider:set(100)
    t.eq(slider.value, 10)
    slider:set(-5)
    t.eq(slider.value, 0)
  end)
end)

t.describe("sparkline", function()
  t.it("draws one cell per value", function()
    local spark = tui.sparkline{ values = { 1, 2, 3, 4 } }
    spark:layout{ x = 1, y = 1, w = 10, h = 1 }
    local s = tui.screen.new(10, 1)
    spark:draw(s)
    local text = s:to_string()
    t.eq(require("termlib.unicode").len(text), 4)
  end)
end)

t.describe("select", function()
  t.it("cycles options", function()
    local changed
    local select = tui.select{
      options = { "a", "b", "c" },
      on_change = function(value) changed = value end,
    }
    select:on_key(key("down"))
    t.eq(select:value(), "b")
    t.eq(changed, "b")
    select:on_key(key("down"))
    select:on_key(key("down")) -- wraps
    t.eq(select:value(), "a")
  end)

  t.it("opens a popup layer on enter", function()
    local terminal = tui.terminal.new{ backend = "headless", script = {}, width = 30, height = 8 }
    local app = tui.app{ terminal = terminal }
    local select = tui.select{ options = { "a", "b" } }
    app:set_root(select)
    select:on_key(key("enter"))
    t.eq(#app.layers, 1)
    local popup = app.layers[1].widget
    popup:close()
    t.eq(#app.layers, 0)
  end)
end)

t.describe("dialog", function()
  t.it("opens centered on a layer and closes with escape", function()
    local terminal = tui.terminal.new{ backend = "headless", script = {}, width = 50, height = 20 }
    local app = tui.app{ terminal = terminal }
    app:set_root(tui.box{})
    local clicked = false
    local dialog = tui.dialog{
      title = "Confirm",
      message = "Are you sure?",
      buttons = {
        { text = "Yes", on_click = function() clicked = true end },
        { text = "No" },
      },
    }
    dialog:open(app)
    t.eq(#app.layers, 1)
    t.ok(dialog.w > 0 and dialog.w < 50, "dialog does not fill the width")
    t.ok(dialog.x > 1, "dialog is centered")
    dialog:on_key(key("escape"))
    t.eq(#app.layers, 0)
    t.not_ok(clicked)
  end)

  t.it("runs button callbacks", function()
    local terminal = tui.terminal.new{ backend = "headless", script = {}, width = 50, height = 20 }
    local app = tui.app{ terminal = terminal }
    app:set_root(tui.box{})
    local clicked = false
    local dialog = tui.dialog{
      title = "Confirm",
      message = "Sure?",
      buttons = { { text = "Yes", on_click = function() clicked = true end } },
    }
    dialog:open(app)
    local row = dialog.children[#dialog.children]
    row.children[1]:activate()
    t.ok(clicked)
    t.eq(#app.layers, 0)
  end)
end)

t.describe("tooltip", function()
  t.it("shows and hides a non-modal layer", function()
    local terminal = tui.terminal.new{ backend = "headless", script = {}, width = 40, height = 10 }
    local app = tui.app{ terminal = terminal }
    app:set_root(tui.box{})
    tui.tooltip.show(app, "hint", 5, 2, { timeout = false })
    t.eq(#app.layers, 1)
    t.not_ok(app.layers[1].modal)
    tui.tooltip.hide(app)
    t.eq(#app.layers, 0)
  end)
end)

t.describe("markdown", function()
  t.it("parses blocks and renders styled segments", function()
    local md = tui.markdown{ text = "# Title\n\nHello **bold** and `code`\n\n- one\n- two\n\n```\nlocal x = 1\n```" }
    md:layout{ x = 1, y = 1, w = 30, h = 20 }
    local lines = md:lines(30)
    t.ok(#lines >= 7)
    local s = tui.screen.new(30, 20)
    md:draw(s)
    local text = s:to_string()
    t.contains(text, "Title")
    t.contains(text, "bold")
    t.contains(text, "• one")
    t.contains(text, "local x = 1")
  end)

  t.it("scrolls", function()
    local md = tui.markdown{ text = string.rep("line\n\n", 40) }
    md:layout{ x = 1, y = 1, w = 20, h = 5 }
    md:on_key(key("end"))
    t.ok(md.scroll > 1)
    md:on_key(key("home"))
    t.eq(md.scroll, 1)
  end)
end)

t.describe("editor", function()
  local function editor(text)
    local e = tui.editor{ text = text or "" }
    e:layout{ x = 1, y = 1, w = 40, h = 10 }
    return e
  end

  t.it("inserts text and newlines", function()
    local e = editor()
    e:insert("hello")
    e:newline()
    e:insert("world")
    t.eq(e:text(), "hello\nworld")
    t.eq(e.cursor.line, 2)
    t.eq(e.cursor.col, 6)
  end)

  t.it("moves and edits", function()
    local e = editor("abc")
    e:move_home()
    e:insert("X")
    t.eq(e:text(), "Xabc")
    e:move_end()
    e:backspace()
    t.eq(e:text(), "Xab")
    e:move_home()
    e:delete_forward()
    t.eq(e:text(), "ab")
  end)

  t.it("undoes and redoes", function()
    local e = editor()
    e:insert("a")
    e:insert("b")
    t.eq(e:text(), "ab")
    e:undo()
    t.eq(e:text(), "a")
    e:undo()
    t.eq(e:text(), "")
    e:redo()
    t.eq(e:text(), "a")
  end)

  t.it("selects and replaces", function()
    local e = editor("hello world")
    e:select_all()
    t.eq(e:selected_text(), "hello world")
    e:insert("bye")
    t.eq(e:text(), "bye")
    t.eq(e:selected_text(), "")
  end)

  t.it("extends selection with shift", function()
    local e = editor("abcd")
    e:move_right(true)
    e:move_right(true)
    t.eq(e:selected_text(), "ab")
    e:backspace()
    t.eq(e:text(), "cd")
  end)

  t.it("handles multi-line selection deletion", function()
    local e = editor("one\ntwo\nthree")
    e:move_down(true)
    e:move_down(true)
    e:backspace()
    t.eq(e:text(), "three")
  end)

  t.it("draws with highlighting and shows the cursor", function()
    local e = tui.editor{
      text = "local x = 1",
      show_numbers = true,
      highlight = function(line)
        return { { start = 1, stop = 5, style = "bold cyan" } }
      end,
    }
    e:layout{ x = 1, y = 1, w = 30, h = 3 }
    e.focused = true
    local s = tui.screen.new(30, 3)
    e:draw(s)
    local text = s:to_string()
    t.contains(text, "local x = 1")
    t.contains(text, "1 ")
  end)

  t.it("handles grapheme clusters as single columns", function()
    local e = editor()
    e:insert("👨‍👩‍👧x")
    t.eq(e:_line_len(1), 2)
    e:move_left()
    e:backspace()
    t.eq(e:text(), "x")
  end)

  t.it("edits at several cursors in one undo step", function()
    local e = editor("aaa\nbbb")
    e.secondary = { { line = 2, col = 1 } }
    e:insert("X")
    t.eq(e:text(), "Xaaa\nXbbb")
    e:undo()
    t.eq(e:text(), "aaa\nbbb")
  end)

  t.it("moves every cursor", function()
    local e = editor("abc\ndef")
    e.secondary = { { line = 2, col = 1 } }
    e:move_right()
    t.eq(e.cursor.col, 2)
    t.eq(e.secondary[1].col, 2)
  end)

  t.it("backspaces at every cursor", function()
    local e = editor("ab\ncd")
    e.cursor = { line = 1, col = 3 }
    e.secondary = { { line = 2, col = 3 } }
    e:backspace()
    t.eq(e:text(), "a\nc")
  end)

  t.it("selects the next occurrence and edits every selection", function()
    local e = editor("foo bar foo baz foo")
    e.cursor = { line = 1, col = 2 }
    t.ok(e:select_next_occurrence(), "the word was not selected")
    t.eq(e:selected_text(), "foo")
    t.ok(e:select_next_occurrence(), "no second occurrence")
    t.eq(#e.secondary, 1)
    e:insert("qux")
    t.eq(e:text(), "qux bar qux baz foo")
    e:undo()
    t.eq(e:text(), "foo bar foo baz foo")
  end)

  t.it("adds a cursor above and below at the same column", function()
    local e = editor("abcd\nefgh\nijkl")
    e.cursor = { line = 2, col = 3 }
    t.ok(e:add_cursor_vertical(-1), "above")
    t.ok(e:add_cursor_vertical(1), "below")
    e:insert("X")
    t.eq(e:text(), "abXcd\nefXgh\nijXkl")
    e:undo()
    t.eq(e:text(), "abcd\nefgh\nijkl")
  end)

  t.it("materializes a column selection as one selection per line", function()
    local e = editor("abcd\nefgh\nijkl")
    e._block_anchor = { line = 1, col = 2 }
    e:_rebuild_block(3, 4)
    t.eq(#e.secondary, 2)
    e:insert("X")
    t.eq(e:text(), "aXd\neXh\niXl")
  end)

  t.it("auto-indents a newline and outdents", function()
    local e = tui.editor{ text = "  if x then", indent_width = 4 }
    e:layout{ x = 1, y = 1, w = 40, h = 10 }
    e.cursor = { line = 1, col = 12 }
    e:newline()
    t.eq(e:text(), "  if x then\n  ")
    e:insert("y")
    e:outdent()
    t.eq(e:text(), "  if x then\ny")
    local block = editor("do {")
    block.cursor = { line = 1, col = 5 }
    block:newline()
    t.eq(block:text(), "do {\n  ")
  end)

  t.it("wraps long lines when wrap is enabled", function()
    local e = tui.editor{ text = "0123456789ABCDEF", wrap = true }
    e:layout{ x = 1, y = 1, w = 8, h = 6 }
    local s = tui.screen.new(8, 6)
    e:draw(s)
    local text = s:to_string()
    t.contains(text, "01234567")
    t.contains(text, "89ABCDEF")
  end)

  t.it("wraps on word boundaries when wrap is enabled", function()
    local e = tui.editor{ text = "hello wonderful world", wrap = true }
    e:layout{ x = 1, y = 1, w = 12, h = 6 }
    local s = tui.screen.new(12, 6)
    e:draw(s)
    local text = s:to_string()
    -- "hello " then "wonderful " then "world": no word is cut in half.
    local lines = {}
    for line in text:gmatch("[^\n]+") do lines[#lines + 1] = (line:gsub("%s+$", "")) end
    t.eq(lines[1], "hello")
    t.eq(lines[2], "wonderful")
    t.eq(lines[3], "world")
  end)

  t.it("folds an indented block and skips it when navigating", function()
    local e = tui.editor{ text = "head\n  a\n  b\ntail", show_numbers = true }
    e:layout{ x = 1, y = 1, w = 20, h = 6 }
    t.eq(e:fold(1), 3)
    t.eq(select(2, e:fold_containing(2)), 3)
    local s = tui.screen.new(20, 6)
    e:draw(s)
    local rendered = s:to_string()
    t.contains(rendered, "head")
    t.not_contains(rendered, "  a")
    t.contains(rendered, "tail")
    -- vertical movement skips the hidden block
    e:goto_line(1, 1)
    e:move_down()
    t.eq(e.cursor.line, 4)
    e:move_up()
    t.eq(e.cursor.line, 1)
    -- navigating into a hidden line unfolds it
    e:goto_line(2, 1)
    t.eq(e:fold_containing(2), nil)
    t.eq(#e:folded_lines(), 0)
  end)

  t.it("toggles bookmarks and navigates them", function()
    local e = tui.editor{ text = "one\ntwo\nthree\nfour", show_numbers = true }
    e:layout{ x = 1, y = 1, w = 20, h = 6 }
    e:goto_line(2, 1)
    t.eq(e:toggle_bookmark(), true)
    e:goto_line(4, 1)
    e:toggle_bookmark()
    t.eq(table.concat(e:bookmark_lines(), ","), "2,4")
    e:goto_line(1, 1)
    t.eq(e:goto_bookmark(1), 2)
    t.eq(e:goto_bookmark(1), 4)
    t.eq(e:goto_bookmark(1), 2) -- wraps forward
    t.eq(e:goto_bookmark(-1), 4) -- wraps backward
    e:goto_line(2, 1)
    e:toggle_bookmark()
    t.eq(table.concat(e:bookmark_lines(), ","), "4")
    local s = tui.screen.new(20, 6)
    e:draw(s)
    t.contains(s:to_string(), "*four")
  end)

  t.it("includes blank lines only while a block continues", function()
    local e = tui.editor{ text = "a\n  b\n\n  c\nd" }
    t.eq(e:fold(1), 4)
    t.eq(e:toggle_fold(1), false)
    t.eq(#e:folded_lines(), 0)
    e:clear_folds()
  end)

  t.it("moves vertically between wrapped chunks", function()
    local e = tui.editor{ text = "0123456789ABCDEF", wrap = true }
    e:layout{ x = 1, y = 1, w = 8, h = 6 }
    e:goto_line(1, 1)
    e:move_down()
    t.eq(e.cursor.line, 1)
    t.eq(e.cursor.col, 9)
    e:move_up()
    t.eq(e.cursor.line, 1)
    t.eq(e.cursor.col, 1)
  end)

  t.it("replaces all occurrences in one undo step, in place", function()
    local e = editor("foo bar foo baz foo")
    local before = e.doc:stats().length
    t.eq(e:replace_all("foo", "quux"), 3)
    t.eq(e:text(), "quux bar quux baz quux")
    t.eq(e.doc:stats().length, before + 3, "each match grew by one byte")
    e:undo()
    t.eq(e:text(), "foo bar foo baz foo", "the whole replacement is one undo step")
    t.eq(e:replace_all("nope", "x"), 0)
    t.eq(e:replace_all("", "x"), 0)
  end)

  t.it("deletes all occurrences when the replacement is empty", function()
    local e = editor("a-b-a-b-a")
    t.eq(e:replace_all("a-", ""), 2)
    t.eq(e:text(), "b-b-a")
    e:undo()
    t.eq(e:text(), "a-b-a-b-a")
  end)

  t.it("selects every occurrence as a cursor", function()
    local e = editor("one two one three one")
    e:goto_line(1, 1)
    t.eq(e:select_all_occurrences(), 3)
    t.eq(#e.secondary, 2)
    -- every selection is editable at once: one undo step
    e:insert("X")
    t.eq(e:text(), "X two X three X")
    e:undo()
    t.eq(e:text(), "one two one three one")
  end)

  t.it("selects all occurrences of an existing selection", function()
    local e = editor("ab ab ab")
    e:select_range(1, 1, 1, 3)
    t.eq(e:select_all_occurrences(), 3)
    t.eq(#e.secondary, 2)
  end)

  t.it("keeps selections correct with combining and wide characters", function()
    -- é is one grapheme (two bytes), 世 is two columns wide
    local e = editor("éx éy éx")
    t.eq(e:replace_all("éx", "世"), 2)
    t.eq(e:text(), "世 éy 世")
    e:undo()
    t.eq(e:text(), "éx éy éx")
  end)
end)

t.describe("file explorer", function()
  t.it("lists directories and navigates", function()
    local base = (t.root or ".") .. "/build/tests/explorer/run-"
      .. (tostring({}):match("0x(%x+)") or tostring(os.time()))
    os.execute("rm -rf " .. base .. " && mkdir -p " .. base .. "/sub")
    local f = assert(io.open(base .. "/a.txt", "w")); f:write("x"); f:close()
    local explorer = tui.fileexplorer{ path = base }
    explorer:layout{ x = 1, y = 1, w = 30, h = 10 }
    t.eq(#explorer.entries, 2)
    t.eq(explorer.entries[1].name, "sub") -- directories first
    t.ok(explorer.entries[1].is_dir)
    local opened
    explorer.on_open = function(path) opened = path end
    explorer:on_key(key("down"))
    explorer:on_key(key("enter"))
    t.eq(opened, base .. "/a.txt")
    explorer:on_key(key("up"))
    explorer:on_key(key("enter")) -- enters sub
    t.eq(explorer.path, base .. "/sub")
    explorer:on_key(key("backspace"))
    t.eq(explorer.path, base)
    os.execute("rm -rf " .. base)
  end)
end)
