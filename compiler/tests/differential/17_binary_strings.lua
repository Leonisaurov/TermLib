-- Strings are byte strings: embedded zeros must survive everywhere.
local s = "a\0b\0c"
print(#s)
print(s:byte(1, -1))
print(s:sub(2, 4):byte(1, -1))
print(("x\0y"):rep(2):byte(1, -1))
print(("a\0b"):reverse():byte(1, -1))
print(("a\0B"):upper():byte(1, -1))
print(("a\0b"):find("\0", 1, true))
print(("a\0b"):gsub("\0", "-"))
print(#(("a\0b") .. ("\0c")))
print(("a\0b"):match("a(.*)"):byte(1, -1))
print(("a\0b"):gmatch(".")())
print(("a\0b"):gmatch(".")())
