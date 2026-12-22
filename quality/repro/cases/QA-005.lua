-- qa: QA-005
-- kind: run
-- severity: medium
-- summary: collectgarbage returns numbers instead of booleans/mode names and ignores unknown options
print(type(collectgarbage("isrunning")), collectgarbage("isrunning"))
print((pcall(collectgarbage, "nonsense")))
print(type(collectgarbage("incremental")))
