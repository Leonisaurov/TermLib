package = "termlib"
version = "0.3.0-1"

-- local build only: luarocks make ignores the source for a rockspec in
-- the current directory
source = { url = "file://." }
description = {
  summary = "Pure-Lua terminal UI framework",
  detailed = "Widgets, diff renderer, Unicode 15.1 grapheme handling, layers, reactive state and POSIX/headless backends - no C modules.",
  license = "MIT",
}
dependencies = { "lua >= 5.1" }
build = {
  type = "builtin",
  modules = {
    ["termlib"] = "./src/termlib/init.lua",
    ["termlib.ansi"] = "./src/termlib/ansi.lua",
    ["termlib.app"] = "./src/termlib/app.lua",
    ["termlib.document"] = "./src/termlib/document.lua",
    ["termlib.document_indexed"] = "./src/termlib/document_indexed.lua",
    ["termlib.event"] = "./src/termlib/event.lua",
    ["termlib.input"] = "./src/termlib/input.lua",
    ["termlib.reactive"] = "./src/termlib/reactive.lua",
    ["termlib.screen"] = "./src/termlib/screen.lua",
    ["termlib.size"] = "./src/termlib/size.lua",
    ["termlib.style"] = "./src/termlib/style.lua",
    ["termlib.terminal"] = "./src/termlib/terminal.lua",
    ["termlib.theme"] = "./src/termlib/theme.lua",
    ["termlib.unicode"] = "./src/termlib/unicode.lua",
    ["termlib.unicode_tables"] = "./src/termlib/unicode_tables.lua",
    ["termlib.utf8"] = "./src/termlib/utf8.lua",
    ["termlib.util"] = "./src/termlib/util.lua",
    ["termlib.wcwidth"] = "./src/termlib/wcwidth.lua",
    ["termlib.widget"] = "./src/termlib/widget.lua",
    ["termlib.widgets.box"] = "./src/termlib/widgets/box.lua",
    ["termlib.widgets.button"] = "./src/termlib/widgets/button.lua",
    ["termlib.widgets.checkbox"] = "./src/termlib/widgets/checkbox.lua",
    ["termlib.widgets.dialog"] = "./src/termlib/widgets/dialog.lua",
    ["termlib.widgets.editor"] = "./src/termlib/widgets/editor.lua",
    ["termlib.widgets.fileexplorer"] = "./src/termlib/widgets/fileexplorer.lua",
    ["termlib.widgets.grid"] = "./src/termlib/widgets/grid.lua",
    ["termlib.widgets.input"] = "./src/termlib/widgets/input.lua",
    ["termlib.widgets.label"] = "./src/termlib/widgets/label.lua",
    ["termlib.widgets.list"] = "./src/termlib/widgets/list.lua",
    ["termlib.widgets.markdown"] = "./src/termlib/widgets/markdown.lua",
    ["termlib.widgets.menu"] = "./src/termlib/widgets/menu.lua",
    ["termlib.widgets.popup"] = "./src/termlib/widgets/popup.lua",
    ["termlib.widgets.progress"] = "./src/termlib/widgets/progress.lua",
    ["termlib.widgets.radio"] = "./src/termlib/widgets/radio.lua",
    ["termlib.widgets.scrollview"] = "./src/termlib/widgets/scrollview.lua",
    ["termlib.widgets.select"] = "./src/termlib/widgets/select.lua",
    ["termlib.widgets.slider"] = "./src/termlib/widgets/slider.lua",
    ["termlib.widgets.sparkline"] = "./src/termlib/widgets/sparkline.lua",
    ["termlib.widgets.spinner"] = "./src/termlib/widgets/spinner.lua",
    ["termlib.widgets.splitpane"] = "./src/termlib/widgets/splitpane.lua",
    ["termlib.widgets.table"] = "./src/termlib/widgets/table.lua",
    ["termlib.widgets.tabs"] = "./src/termlib/widgets/tabs.lua",
    ["termlib.widgets.textarea"] = "./src/termlib/widgets/textarea.lua",
    ["termlib.widgets.tooltip"] = "./src/termlib/widgets/tooltip.lua",
    ["termlib.widgets.treeview"] = "./src/termlib/widgets/treeview.lua",
  },
}
