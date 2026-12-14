-- acme.solar 1.1.0: needs the 2.x color API (ansi() returns a table).
local color = require("acme.color")

return {
  name = "acme.solar",
  version = "1.1.0",
  kind = "theme",
  requires = { "termlib>=0.3" },
  value = {
    accent = color.ansi("yellow").code,
    border = color.ansi("magenta").code,
  },
}
