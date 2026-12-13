-- Example Notes plugin: a command that counts words in the open note.
-- Notes loads every *.lua file in NOTES_DIR/plugins that returns a table
-- with a setup(context) function.
return {
  name = "wordcount",
  setup = function(context)
    context.register_command("wordcount", {
      description = "Count words in the current note",
      keys = { "f4" },
      run = function()
        local text = context.editor:text()
        local _, words = text:gsub("%S+", "%0")
        local lines = context.editor:document():line_count()
        context.set_status(words .. " words, " .. lines .. " lines")
      end,
    })
  end,
}
