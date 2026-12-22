-- qa: QA-003
-- kind: run
-- repeat: 5
-- severity: high
-- summary: coroutine.wrap loses the error object (nondeterministic)
local f = coroutine.wrap(function() error("wrapped", 0) end)
local ok, err = pcall(f)
print(ok, err)
