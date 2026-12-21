-- qa: QA-013
-- kind: run
-- severity: medium
-- summary: gsub inserts an extra substitution when the pattern matches empty right after a match
print(("a b cd"):gsub(" *", "-"))
