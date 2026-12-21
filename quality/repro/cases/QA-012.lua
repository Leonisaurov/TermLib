-- qa: QA-012
-- kind: run
-- severity: high
-- summary: a standard-library module cannot be resolved by require
local m = require("utf8")
print(type(m))
