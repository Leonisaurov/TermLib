-- Quality Lab findings that are stable, valid Lua: each line must match the
-- reference.  Error text is not printed (Lua does not contract it).
print("isrunning", type(collectgarbage("isrunning")))
-- The initial mode depends on the build's startup GC state, so only the
-- switches are contracted: each returns the mode it just left.
local m1 = collectgarbage("incremental")
local m2 = collectgarbage("generational")
local m3 = collectgarbage("incremental")
print("mode", type(m1), m2, m3)
print("bogus", (pcall(collectgarbage, "bogus")))

-- QA-009: a continuation byte or an out-of-range position is rejected.
local e = "\195\169"  -- é
print("offset cont", (pcall(utf8.offset, e, 1, 2)))
print("offset pos", (pcall(utf8.offset, e, 1, 4)))
print("offset ok", utf8.offset(e, 1), utf8.offset(e, 2), utf8.offset(e, -1))

-- QA-013: an empty match right after a match must not add a substitution.
print("gsub", ("a b cd"):gsub(" *", "-"))

-- QA-014: an impossible result range is rejected.
print("unpack", (pcall(table.unpack, {}, 0, (1 << 31) - 1)))
print("unpack empty", table.unpack({}, 2, 1))

-- QA-015: an inconsistent order function and a huge __len are rejected.
print("sort bad cmp", (pcall(table.sort, { 1, 2, 3, 4 }, function() return true end)))
local huge = setmetatable({}, { __len = function() return math.maxinteger end })
print("sort huge", (pcall(table.sort, huge)))

-- QA-016: a non-integer __len is rejected by the table library.
local weird = setmetatable({}, { __len = function() return "abc" end })
print("insert len", (pcall(table.insert, weird, 1)))
print("concat len", (pcall(table.concat, weird)))

-- Length metamethods are honored where the reference uses luaL_len.
local proxy = setmetatable({ 10, 20, 30 }, { __len = function() return 3 end })
print("concat proxy", table.concat(proxy, ","))

-- QA-008: os.date("*t") is a field table (UTC epoch is deterministic).
local d = os.date("!*t", 0)
print("date", d.year, d.month, d.day, d.hour, d.min, d.sec, d.wday, d.yday, d.isdst)
print("date roundtrip", os.time(os.date("*t", 1234567890)) == 1234567890)

-- QA-008: os.time with a table validates and normalizes like the reference.
local norm = { year = 2000, month = 13, day = 32, hour = 25 }
local stamp = os.time(norm)
print("normalize", stamp, norm.year, norm.month, norm.day, norm.hour, norm.min)
print("time missing", (pcall(os.time, {})))
print("time bad field", (pcall(os.time, { year = 2000, month = "x" })))

-- io.tmpfile is a real anonymous file.
local tf = io.tmpfile()
tf:write("hello")
tf:seek("set")
print("tmpfile", tf:read(1), tf:read("a"))
tf:close()

-- Official-suite driven checks: argument validation, iterator identity,
-- gmatch empty matches, utf8.codes positions, isyieldable(thread).
print("type no arg", (pcall(type)))
print("ipairs identity", ipairs({}) == ipairs({}))
do
  local res, i = "", 1
  local sub = "a b c d"
  for p, e in sub:gmatch("()%s*()") do
    res = res .. sub:sub(i, p - 1) .. "-"
    i = e
  end
  print("gmatch empty", res)
end
local codes = utf8.codes("")  -- the iterator itself, not a fresh codes() call
print("codes bogus", codes("", 2), codes("", -1), codes("", math.mininteger))
print("codes invalid", (pcall(utf8.codes, "\128")))
local co = coroutine.create(function() end)
print("isyieldable", coroutine.isyieldable(co), coroutine.isyieldable())
print("gc tuning", type(collectgarbage("setpause", 150)), type(collectgarbage("setstepmul", 200)))
local ea = setmetatable({}, { __eq = function() return true end })
local eb = setmetatable({}, { __eq = function() return true end })
print("eq different mm", ea == eb)

-- io.lines(path, formats) reads with every format
local lp = os.tmpname()
local lf = assert(io.open(lp, "w")); lf:write("1 2\n3 4\n"); lf:close()
local sum = 0
for a, b in io.lines(lp, "n", "n") do sum = sum + a + b end
os.remove(lp)
print("lines formats", sum)

-- The reference's size and literal-form checks
print("rep too large", (pcall(string.rep, "aa", 1 << 30)))
print("q table", (pcall(string.format, "%q", {})))
print("bad __tostring", (pcall(tostring, setmetatable({}, { __tostring = function() return {} end }))))

-- The reference's conversion-specification validation
for _, bad in ipairs({ "%100.3d", "%1.100d", "%t", "%010c", "%.10c", "%0.34s", "%#i", "%0.s", "%10q" }) do
  print("fmt " .. bad, (pcall(string.format, bad, 10)))
end
print("fmt F", (pcall(string.format, "%F", 10)))
print("fmt pad", string.format("%-5c|", 97), string.format("%.0s", "alo"), string.format("%.s", "alo"))

-- next and the ipairs iterator return one nil (or the index) at the end,
-- not zero results: the count is observable through select('#').
print("next count", select("#", next({})))
local aux = ipairs({})
print("ipairs count", select("#", aux({}, 0)), select("#", aux({ 1 }, 0)))

-- %p and the utf8 position checks
print("p", string.format("%p", 4), string.format("%p", true), string.format("%p", nil),
  string.format("%p", {}) ~= "(null)")
print("p bad", (pcall(string.format, "%3.1p", {})))
print("utf8 len bounds", (pcall(utf8.len, "abc", 0, 2)), (pcall(utf8.len, "abc", 1, 4)))
print("utf8 cp bounds", (pcall(utf8.codepoint, "abc", 4)), (pcall(utf8.codepoint, "abc", 1, 4)))

-- QA-031: an empty capture is the first thing written to the pattern buffer
-- (memcpy with a null destination and zero length was undefined behaviour).
print("pm empty capture", ("abc"):match("(b*)"), ("abc"):match("(x*)"), ("abc"):gsub("(x*)", "[%1]"))

-- QA-032: the ipairs counter wraps at math.maxinteger (luaL_intop uses
-- unsigned arithmetic; a signed increment is undefined behaviour).
local itmax, smax = ipairs({ [math.maxinteger] = "x" })
local mk, mv = itmax(smax, math.maxinteger - 1)
print("ipairs max", mk, mv)
print("ipairs wrap", itmax(smax, math.maxinteger))

-- table.concat at the integer limits: the loop must stop at the last index
-- instead of wrapping past it (official strings.lua).
local maxi, mini = math.maxinteger, math.mininteger
print("concat max", table.concat({ [maxi] = "alo", [maxi - 1] = "y" }, "-", maxi - 1, maxi))
print("concat empty range", table.concat({}, "x", maxi, mini))

-- tonumber with a base skips any whitespace around the digits (official
-- math.lua).
for base = 2, 10 do
  local i2 = base * base
  local i10 = i2 * i2 * i2 * i2 * i2
  assert(tonumber("\t10000000000\t", base) == i10)
end
print("tonumber bases ok")
