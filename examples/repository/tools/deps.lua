-- Author tool: inspect the dependency resolution of a package using the real
-- luamake resolver against a repository (nothing is installed).
--
-- usage: lua examples/repository/tools/deps.lua <repo-dir> <name> [constraint]

local script = arg and arg[0] or ""
local repo = script:match("^(.*)[/\\]tools[/\\][^/\\]*$") or "."
local root = repo .. "/../.."
package.path = root .. "/?.lua;" .. root .. "/src/?.lua;"
  .. root .. "/src/?/init.lua;" .. package.path

local util = require("luamake.util")
local Project = require("luamake.project")
local pkgmod = require("luamake.package")

local repo_dir = arg[1]
local name = arg[2]
local constraint = arg[3]
if not repo_dir or not name then
  io.stderr:write("usage: deps.lua <repo-dir> <name> [constraint]\n")
  os.exit(2)
end

repo_dir = util.absolute(repo_dir)
local scratch = root .. "/build/repository-demo/deps-project"
util.mkdir_p(scratch)
util.write_file(util.join(scratch, "xmake.lua"), string.format(
  'add_repositories(%q)\nadd_requires(%q)\ntarget("deps")\n    set_kind("phony")\n',
  repo_dir, name .. (constraint and (" " .. constraint) or "")))

local project = Project.new(scratch, "xmake.lua"):load()
local requirements = pkgmod.collect_requirements(project)
local resolved, err = pkgmod.resolve_graph(project, requirements, nil, {})
if not resolved then
  io.stderr:write((err or "cannot resolve") .. "\n")
  os.exit(1)
end
for _, pkg in ipairs(resolved) do
  local deps = pkg.dep_names and #pkg.dep_names > 0
    and (" <- " .. table.concat(pkg.dep_names, ", ")) or ""
  print(string.format("%-16s %-8s %-8s %s%s", pkg.name, pkg.version,
    pkg.kind or "", pkg.source or "", deps))
end
