-- qa: QA-014
-- kind: run
-- severity: medium
-- summary: table.unpack does not reject an impossible result range
print((pcall(table.unpack, {}, 0, (1 << 31) - 1)))
