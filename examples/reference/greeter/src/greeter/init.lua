local format = require("greeter.format")

local M = {}

function M.greet(name, punctuation)
  return format.line("Hello", name, punctuation or "!")
end

return M
