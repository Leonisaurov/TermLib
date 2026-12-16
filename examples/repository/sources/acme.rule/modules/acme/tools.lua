-- acme.tools: a luamake extension module delivered by a package.
-- The project adds this package's modules/ directory with add_moduledirs()
-- and references the hooks by name (on_config("acme.tools.configure")).
local M = {}

function M.configure(target)
  target:add("defines", "ACME_RULE=1")
  print("acme.tools: configured " .. target.name)
end

return M
