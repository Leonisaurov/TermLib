-- Build a standalone workload from an unchanged LuaWebFramework request.lua.
-- Usage: lua make.lua /path/to/request.lua /path/to/generated_workload.lua
local request_path = assert(arg[1], "request.lua path required")
local output_path = assert(arg[2], "generated workload path required")
local f = assert(io.open(request_path, "rb"))
local request_source = f:read("*a")
f:close()

local workload = [=[
local module = (function()
]=] .. request_source .. [=[
end)()

local N = 50000
local checksum = 0
local real_print = print
print = function() end
local started = os.clock()
for i = 1, N do
  local path = "/asset/" .. tostring(i % 257) .. ".html"
  local lines = {
    "GET " .. path .. " HTTP/1.1",
    "Host: example.test",
    "Accept: text/html,application/xhtml+xml",
    "User-Agent: LuaWebFramework-bench/1",
    "Connection: close",
    "X-Request-Id: " .. tostring(i),
    "X-Route-Bucket: " .. tostring(i % 17),
    "",
  }
  local index = 0
  local client = {}
  function client:receive(pattern)
    assert(pattern == "*l")
    index = index + 1
    return lines[index]
  end
  local request = module.get_request(client)
  assert(request.req.method == "GET" and request.req.path == path and
    request.req.protocol == "HTTP/1.1" and request.headers.Host == "example.test")
  checksum = checksum + #request.req.path + #request.req.method +
    #request.req.protocol + #request.headers.Host +
    #request.headers["X-Request-Id"] + #request.headers["X-Route-Bucket"]
end
local elapsed = os.clock() - started
print = real_print
print(string.format("LWF_REQUEST n=%d checksum=%d cpu_s=%.6f req_s=%.2f",
  N, checksum, elapsed, N / elapsed))
]=]

local out = assert(io.open(output_path, "wb"))
out:write(workload)
out:close()
io.write("generated " .. output_path .. " from " .. request_path .. "\n")
