-- Example external TermLib extension: a theme that depends on another
-- extension. Nothing here touches a private TermLib module.
return {
  name = "acme.theme",
  version = "1.1.0",
  kind = "theme",
  requires = { "termlib>=0.3" },
  setup = function(ctx)
    local style = require("termlib").style
    ctx.registry:get("acme.theme").value = {
      accent = style.new("magenta"),
      border = style.new("bright_magenta"),
    }
  end,
  teardown = function(ctx)
    ctx.registry:get("acme.theme").value = nil
  end,
}
