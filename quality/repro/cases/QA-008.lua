-- qa: QA-008
-- kind: run
-- severity: medium
-- summary: os.date("*t") returns a string instead of a table
local t = os.date("!*t", 0)
print(type(t), type(t) == "table" and t.year or t)
