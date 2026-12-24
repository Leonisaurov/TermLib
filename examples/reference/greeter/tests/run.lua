package.path = "src/?.lua;src/?/init.lua;" .. package.path
local greeter = require("greeter")
local config = require("greeter.config")

assert(greeter.greet("TermLib") == "Hello, TermLib!", greeter.greet("TermLib"))
assert(greeter.greet("  ") == "Hello, world!", "empty names fall back")
assert(config.parse("name = Ada # comment\npunctuation = ?").name == "Ada")
local loaded = config.load("greeter.conf")
assert(greeter.greet(loaded.name, loaded.punctuation) == "Hello, TermLib!")
print("greeter tests ok")
