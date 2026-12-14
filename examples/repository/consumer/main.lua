-- Consumer of the local demo repository: both packages are installed by
-- luamake, and the transitive acme.color dependency arrives with them.
local color = require("acme.color")
local solar = require("acme.solar")
local gauge = require("acme.gauge")

print("acme.color ansi:", string.format("%q", color.ansi("cyan")))
print("acme.solar accent:", string.format("%q", solar.value.accent))
print("mixed channel:", color.mix(0, 255, 0.5))

-- The widget needs TermLib; it is exercised only when the framework is on the
-- path (the package itself only declares the requirement).
local ok, tui = pcall(require, "termlib")
if ok then
  local registry = tui.plugin.new{ version = tui.version }
  registry:register(gauge)
  registry:register(solar)
  registry:load("acme.gauge")
  local label = registry:get("acme.gauge").value{ value = 70 }
  print("gauge text:", label.text)
  registry:dispose()
else
  print("termlib not on the path; widget not instantiated")
end
