-- One isolated ephemeron case: a key<->value cycle through weak keys must
-- be collected.  Kept alone so a GC trace of this program is unambiguous.
local e = setmetatable({}, { __mode = "k" })
do
  local k1, k2 = {}, {}
  e[k1] = k2
  e[k2] = { k1 }
end
collectgarbage()
print("eph cycle", next(e) == nil)
