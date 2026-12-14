-- acme.plugin: a TermLib plugin descriptor (public plugin API only).
local color = require("acme.color")

local M = {
  name = "acme.plugin",
  version = "1.0.0",
  kind = "plugin",
  requires = { "termlib>=0.3" },
}

function M.setup(ctx)
  -- ctx is the registry context: expose the helper as a plugin service.
  return { accent = color.ansi("cyan") }
end

function M.teardown(_ctx, handle)
  handle.accent = nil
end

return M
