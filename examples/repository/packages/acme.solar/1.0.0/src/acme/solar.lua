-- acme.solar: a TermLib theme extension delivered as a package.
-- It uses only public TermLib APIs and depends on acme.color.
local color = require("acme.color")

return {
  name = "acme.solar",
  version = "1.0.0",
  kind = "theme",
  requires = { "termlib>=0.3" },
  value = {
    accent = color.ansi("yellow"),
    border = color.ansi("magenta"),
  },
}
