-- os.execute() without a command asks whether the platform shell is
-- available; Lua 5.4 exposes that result as a boolean.
local available = os.execute()
assert(type(available) == "boolean")
print("shell available", available)
