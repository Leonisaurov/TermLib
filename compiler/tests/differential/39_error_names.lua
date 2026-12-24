-- Error details must match the reference exactly: the name of a value, or
-- no name at all.  The reference's TESTSET is opaque to its getobjname, an
-- active local wins over anything a register inherited, and an error with
-- no name must not inherit a stale one from the previous instruction.
-- Only the detail after "attempt" is compared: the chunk-name prefix of a
-- statically resolved load is the file, not the string.
local function run(f)
  local ok, msg = pcall(f)
  return (msg:match("attempt.*$") or msg)
end

print(run(assert(load("aaa={}; x=(aaa or aaa)+(aaa and aaa)"))))
print(run(assert(load("aaa={}; (aaa or aaa)()"))))
print(run(assert(load("aaa=1; local aaa,bbbb=2,3; aaa = math.sin(1) and bbbb(3)"))))
print(run(assert(load("aaa=1; local aaa,bbbb=2,3; aaa = bbbb(1) or aaa(3)"))))
print(run(assert(load("local a,b,c,f = 1,1,1; f((a and b) or c)"))))
print(run(assert(load("local a,b,c = 1,1,1; ((a and b) or c)()"))))
print(run(assert(load("local a = setmetatable({}, {__add = 34}); a = a + 1"))))
print(run(assert(load("local a = setmetatable({}, {__lt = {}}); a = a < 1"))))
print(run(assert(load("local a = setmetatable({}, {__index = 10}).x"))))
print(run(assert(load("local a = setmetatable({}, {__newindex = 10}); a.x = 1"))))
