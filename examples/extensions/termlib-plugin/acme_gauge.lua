-- Example external TermLib extension: a widget factory provided as an
-- ordinary module. It lives outside src/ and is installed like any Lua module
-- (package.path), using only the public API.
local function gauge(opts)
  local tui = require("termlib")
  local value = math.max(0, math.min(100, (opts and opts.value) or 0))
  local filled = math.floor(value / 10)
  return tui.label{
    text = string.format("[%3d%%] %s%s", value,
      string.rep("#", filled), string.rep(".", 10 - filled)),
  }
end

return {
  name = "acme.gauge",
  version = "1.0.0",
  kind = "widget",
  requires = { "termlib>=0.3" },
  value = gauge,
}
