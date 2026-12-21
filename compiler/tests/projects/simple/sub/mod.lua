local util = require("util")
local M = {}
function M.double(n)
  return n * 2
end
function M.shout()
  return util.greet("loud"):upper()
end
return M
