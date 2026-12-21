-- Dynamic corpus: patterns built at run time.
local pat = "(%a+)=(%d+)"
local s = "a=1 b=22"
for k, v in s:gmatch(pat) do print("match", k, v) end
local re = ("%d+"):rep(1)
print("gsub", (("x1y22"):gsub(re, function(d) return "[" .. d .. "]" end)))
print("find", s:find(pat))
