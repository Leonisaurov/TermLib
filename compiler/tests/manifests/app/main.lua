-- Dynamic module selection: the manifest closes the set of modules.
local names = { "plugin_a", "plugin_b" }
local chosen = names[1]
local plugin = require(chosen)
print("plugin", plugin.value)
local util = require("util")
print(util.greet("manifest"))
print("asset", require("data.txt"))
