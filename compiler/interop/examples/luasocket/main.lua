-- Authentic LuaSocket 3.1.0 on the LuaNC runtime: a TCP loopback exchange,
-- a UDP datagram and a timeout, all through the library's own C core.
local socket = require("socket.core")

local function check(cond, what)
  if not cond then error("luasocket test failed: " .. what, 2) end
end

-- TCP: a server on an ephemeral port, a client, both ends exchanging lines.
local server = assert(socket.tcp())
assert(server:bind("127.0.0.1", 0))
assert(server:listen(1))
local host, port = server:getsockname()
check(host == "127.0.0.1", "server address " .. tostring(host))
check(tonumber(port) ~= nil, "server port " .. tostring(port))
port = tonumber(port)

local client = assert(socket.tcp())
assert(client:connect(host, port))
local peer = assert(server:accept())
client:send("ping\n")
check(peer:receive("*l") == "ping", "server read the client line")
peer:send("pong\n")
check(client:receive("*l") == "pong", "client read the server line")

-- Binary payloads keep their length.
local blob = "\0\1\2\255payload"
client:send(blob)
check(peer:receive(#blob) == blob, "binary payload")

-- A receive timeout is reported by the library, not by a hang.
client:settimeout(0.05)
local data, err, partial
client:settimeout(0)
data, err = client:receive(1)
check(data == nil and (err == "timeout" or err == "wantread" or partial ~= nil),
  "non-blocking receive: " .. tostring(err))
client:close()
peer:close()
server:close()

-- UDP: one datagram from a sender to a receiver.
local sender = assert(socket.udp())
local receiver = assert(socket.udp())
assert(receiver:setsockname("127.0.0.1", 0))
local rhost, rport = receiver:getsockname()
assert(sender:sendto("datagram", rhost, rport))
local got, err2 = receiver:receive()
check(got == "datagram", "udp receive " .. tostring(err2))
sender:close()
receiver:close()

-- Name resolution of the loopback name through the system resolver.
local addr = socket.dns.toip("localhost")
check(addr ~= nil, "localhost resolves")

print("luasocket ok tcp/udp/timeout")
