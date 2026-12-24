-- DB Explorer entry point.
--
--   lua main.lua [database.sqlite]
--
-- From a source checkout TermLib is found next to the app; outside it, point
-- LUA_PATH at an installed TermLib (see README.md).

local here = ((arg and arg[0]) or ""):match("^(.*)[/\\][^/\\]*$") or "."
local prefix = here:match("^(.-)apps[/\\]dbexplorer$")
if prefix ~= nil then
  local root = prefix:gsub("[/\\]$", "")
  if root == "" then root = "." end
  package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. (package.path or "")
end
package.path = here .. "/?.lua;" .. here .. "/?/init.lua;" .. (package.path or "")

local explorer = require("dbexplorer.app")
explorer.new{ db = arg and arg[1] or nil }:run()
