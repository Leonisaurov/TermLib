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
