-- The real LuaNC CLI, compiled natively: `luanc_cli compile file.lua -o out`.
-- No manifest loader is passed: evaluating manifests needs load(), which a
-- strict artifact does not have (docs/contracts.md).
local cli = require("luanc.cli")
os.exit(cli.main(arg, {}))
