-- qa: QA-002
-- kind: run
-- severity: medium
-- summary: string.format("%q") quotes numbers and booleans, so the result no longer round-trips
print(string.format("%q %q %q", 1.5, 42, true))
