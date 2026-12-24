local config = require("greeter.config")
local greeter = require("greeter")

local path = arg and arg[1] or "greeter.conf"
local opts = config.parse("name=TermLib\npunctuation=!")
local ok, loaded = pcall(config.load, path)
if ok then opts = loaded end
print(greeter.greet(opts.name, opts.punctuation))
