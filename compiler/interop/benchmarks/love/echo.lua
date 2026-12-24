-- Echo worker: one answer per request on a second channel, until "stop".
local req, res = ...
while true do
  local v = req:demand()
  if v == "stop" then break end
  res:push(v)
end
