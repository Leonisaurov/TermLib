function apitest_reenter(f, x) return f(x) end
function apitest_callback(x) return x * 2 end

local api = require("apitest")

for _, name in ipairs({ "stack", "tables", "strings", "refs", "upvalues",
                        "userdata", "pcall", "thread", "reentrant", "misc" }) do
  local ok, err = pcall(api[name])
  if not ok then
    io.stderr:write(name .. ": " .. tostring(err) .. "\n")
    os.exit(1)
  end
  io.write(name, " ")
end
collectgarbage()
print("ok")
