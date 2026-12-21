-- Quality corpus: standard library inventory (Lua 5.4 manual surface).
-- Compared as `name=type`; a missing function shows as name=nil.
local groups = {
  _G = { "assert", "collectgarbage", "dofile", "error", "getmetatable", "ipairs",
    "load", "loadfile", "next", "pairs", "pcall", "print", "rawequal", "rawget",
    "rawlen", "rawset", "require", "select", "setmetatable", "tonumber",
    "tostring", "type", "warn", "xpcall", "_G", "_VERSION" },
  coroutine = { "close", "create", "isyieldable", "resume", "running", "status", "wrap", "yield" },
  string = { "byte", "char", "dump", "find", "format", "gmatch", "gsub", "len",
    "lower", "match", "pack", "packsize", "rep", "reverse", "sub", "unpack", "upper" },
  table = { "concat", "insert", "move", "pack", "remove", "sort", "unpack" },
  math = { "abs", "acos", "asin", "atan", "ceil", "cos", "deg", "exp", "floor",
    "fmod", "huge", "log", "max", "maxinteger", "min", "mininteger", "modf", "pi",
    "rad", "random", "randomseed", "sin", "sqrt", "tan", "tointeger", "type", "ult" },
  io = { "close", "flush", "input", "lines", "open", "output", "popen", "read",
    "stderr", "stdin", "stdout", "tmpfile", "type", "write" },
  os = { "clock", "date", "difftime", "execute", "exit", "getenv", "remove",
    "rename", "setlocale", "time", "tmpname" },
  utf8 = { "char", "charpattern", "codepoint", "codes", "len", "offset" },
  package = { "config", "cpath", "loaded", "loadlib", "path", "preload",
    "searchers", "searchpath" },
}
local lines = {}
for _, group in ipairs({ "_G", "coroutine", "string", "table", "math", "io", "os", "utf8", "package" }) do
  local t = _G[group]
  local prefix = group == "_G" and "" or (group .. ".")
  local out = {}
  for _, name in ipairs(groups[group]) do
    local v
    if group == "_G" then v = _G[name] else v = t and t[name] end
    out[#out + 1] = name .. "=" .. type(v)
  end
  lines[#lines + 1] = prefix .. "[" .. table.concat(out, " ") .. "]"
end
print(table.concat(lines, "\n"))
