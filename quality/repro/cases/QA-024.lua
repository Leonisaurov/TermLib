-- qa: QA-024
-- kind: run
-- severity: medium
-- summary: string.pack/unpack round-trip for "B" fails (official tpack.lua:41)
print(string.unpack("B", string.pack("B", 0xff)))
