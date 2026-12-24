-- Regression probe for timed-out terminal reads (G7.0).
--
-- `stty raw min 0 time 1` makes a terminal read return after ~0.1 s with no
-- data; the reference implementation clears the stream error/EOF state at
-- the start of every read, so a timeout must never poison later reads.
-- This script performs three expired reads, then waits for characters and
-- echoes them until "q" (or a deadline).  A driver feeds "abcq" through a
-- PTY once "READY" appears and compares the output of the interpreter and
-- of the LuaNC-compiled executable.
local function stty(args) os.execute("stty " .. args) end

stty("raw -echo min 0 time 1")
io.write("READY\n")
io.flush()

for i = 1, 3 do
  local x = io.stdin:read(1)
  io.write("timeout ", i, ": ", tostring(x), "\n")
  io.flush()
end

local got = {}
local deadline = os.time() + 5
while os.time() < deadline do
  local c = io.stdin:read(1)
  if c then
    got[#got + 1] = c
    if c == "q" then break end
  end
end

stty("sane")
io.write("GOT ", table.concat(got), "\n")
io.flush()
os.exit(got[#got] == "q" and 0 or 1)
