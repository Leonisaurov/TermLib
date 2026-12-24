-- qa: QA-006
-- kind: run
-- severity: high
-- summary: documented standard-library surface is incomplete
local missing = {}
for _, name in ipairs({ "warn", "string.pack", "string.packsize", "string.unpack",
  "table.move", "math.sin", "math.ult", "io.tmpfile", "os.setlocale" }) do
  local v = _G
  for part in name:gmatch("[^%.]+") do v = v and v[part] end
  if type(v) ~= "function" then missing[#missing + 1] = name end
end
print("missing:", table.concat(missing, ","))
