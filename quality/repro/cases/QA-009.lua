-- qa: QA-009
-- kind: run
-- severity: low
-- summary: utf8.offset accepts an initial position on a continuation byte
print((pcall(utf8.offset, "héllo", 1, 3)))
