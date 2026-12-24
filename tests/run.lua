-- Test runner. Works from the repository root or any directory:
--   lua tests/run.lua

local script = arg and arg[0] or "tests/run.lua"
local dir = script:match("^(.*)[/\\][^/\\]*$") or "."
local root = dir:gsub("[/\\]tests$", "")
if root == dir then root = "." end

package.path = root .. "/src/?.lua;"
  .. root .. "/src/?/init.lua;"
  .. root .. "/?.lua;"
  .. root .. "/tests/?.lua;"
  .. root .. "/apps/?.lua;"
  .. root .. "/apps/dbexplorer/?.lua;"
  .. root .. "/apps/logviewer/?.lua;"
  .. package.path

local harness = require("harness")
harness.root = root

local test_files = {
  "test_utf8",
  "test_wcwidth",
  "test_unicode",
  "test_unicode_conformance",
  "test_text_concepts",
  "test_style",
  "test_screen",
  "test_render_regions",
  "test_input",
  "test_widgets",
  "test_widgets2",
  "test_components",
  "test_document",
  "test_compaction",
  "test_engine",
  "test_reactive",
  "test_process",
  "test_async",
  "test_app",
  "test_luamake",
  "test_dist_install",
  "test_native",
  "test_objcache",
  "test_remote_cache",
  "test_corpus",
  "test_evaluator",
  "test_luanc_backend",
  "test_pkgtool",
  "test_package",
  "test_love",
  "test_sdk",
  "test_plugin",
  "test_caps",
  "test_studio",
  "test_dbexplorer",
  "test_dbexplorer_app",
  "test_logviewer",
  "test_logviewer_app",
  "test_modules",
  "test_accessibility",
}

for _, name in ipairs(test_files) do
  require(name)
end

harness.report()
