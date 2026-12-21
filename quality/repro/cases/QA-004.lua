-- qa: QA-004
-- kind: run
-- severity: medium
-- summary: ephemeron tables do not converge; a key<->value cycle through weak keys is never collected
local e = setmetatable({}, { __mode = "k" })
do local k1, k2 = {}, {}; e[k1] = k2; e[k2] = { k1 } end
collectgarbage(); collectgarbage()
print(next(e) == nil)
