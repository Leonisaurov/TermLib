-- print flushes every line, like the reference (lua_writeline): output
-- interleaves predictably with child processes and pipes.
print("before")
os.execute("echo child")
print("after")
io.write("tail")
