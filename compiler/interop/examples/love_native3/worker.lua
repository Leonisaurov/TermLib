-- One L3 worker: it runs in its own engine thread state, over the same
-- compiled code as the main state.  Channels arrive as arguments.
local thread = require("love.thread")
local req, res = ...
local named = thread.getChannel("l3-shared")
while true do
  local job = req:demand()
  if job == "stop" then break end
  res:push(job * job)
  named:push((job * job) % 7)
end
res:push("done")
