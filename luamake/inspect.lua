-- luamake: public project inspection API.
--
-- Studio (and any other UI) reads project state through this module instead
-- of touching Project/Target internals. All returned tables are plain data.

local M = {}

local function copy_list(list)
  local out = {}
  for index, value in ipairs(list or {}) do out[index] = value end
  return out
end

--- Summary of a loaded project.
function M.project(project)
  return {
    name = project.name,
    version = project.version,
    rootdir = project.rootdir,
    mode = project:mode(),
    targets = M.target_names(project),
    repositories = copy_list(project.repositories),
    requires = copy_list(project.requires),
  }
end

function M.target_names(project)
  local names = {}
  for _, target in ipairs(project.targets or {}) do names[#names + 1] = target.name end
  return names
end

--- Plain description of one target.
function M.target(project, name)
  local target = project:get(name)
  if not target then return nil end
  return {
    name = target.name,
    kind = target.kind,
    default = target.default,
    files = copy_list(target.files),
    deps = copy_list(target.deps),
    includedirs = copy_list(target.includedirs),
    defines = copy_list(target.defines),
    links = copy_list(target.links),
    linkdirs = copy_list(target.linkdirs),
    packages = copy_list(target.packages),
    output = target:output_file(),
  }
end

--- Direct dependency edges as { from = ..., to = ... }.
function M.edges(project)
  local edges = {}
  for _, target in ipairs(project.targets or {}) do
    for _, dep in ipairs(target.deps or {}) do
      edges[#edges + 1] = { from = target.name, to = dep }
    end
  end
  return edges
end

--- ASCII tree of the dependency graph (roots = targets nobody depends on).
function M.tree(project)
  local children = {}
  local has_parent = {}
  for _, edge in ipairs(M.edges(project)) do
    children[edge.from] = children[edge.from] or {}
    table.insert(children[edge.from], edge.to)
    has_parent[edge.to] = true
  end
  for name in pairs(children) do
    table.sort(children[name])
  end
  local lines = {}
  local function walk(name, prefix, last, seen, depth)
    local marker = depth == 0 and "" or (last and "└─ " or "├─ ")
    lines[#lines + 1] = prefix .. marker .. name
    if seen[name] then
      lines[#lines + 1] = prefix .. (depth == 0 and "" or (last and "   " or "│  ")) .. "(cycle)"
      return
    end
    seen[name] = true
    local list = children[name] or {}
    local child_prefix = prefix .. (depth == 0 and "" or (last and "   " or "│  "))
    for index, child in ipairs(list) do
      walk(child, child_prefix, index == #list, seen, depth + 1)
    end
    seen[name] = nil
  end
  local roots = {}
  for _, target in ipairs(project.targets or {}) do
    if not has_parent[target.name] then roots[#roots + 1] = target.name end
  end
  table.sort(roots)
  for _, root in ipairs(roots) do walk(root, "", true, {}, 0) end
  return table.concat(lines, "\n")
end

--- Packages from the lockfile plus what is installed in the cache.
function M.packages(project)
  local package = require("luamake.package")
  local locked = package.read_lock(project) or {}
  local installed = {}
  for _, item in ipairs(package.list_installed(project)) do
    installed[item.name] = item
  end
  local entries = {}
  for name, pkg in pairs(locked) do
    entries[#entries + 1] = {
      name = name,
      version = pkg.version,
      kind = pkg.kind,
      source = pkg.source,
      sha256 = pkg.sha256,
      installed = installed[name] ~= nil,
      dir = installed[name] and installed[name].dir,
    }
  end
  table.sort(entries, function(a, b) return a.name < b.name end)
  return entries
end


--- First runnable target for `luamake run`: a default binary first, then a
-- binary, then a default test, then any test/phony, then the first target.
-- Studio and other front ends use this instead of hard-coding "hello".
function M.default_run(project)
  local targets = project.targets or {}
  local function pick(kind, default_only)
    for _, target in ipairs(targets) do
      if target.kind == kind and (not default_only or target.default) then return target.name end
    end
  end
  return pick("binary", true) or pick("binary", false)
    or pick("test", true) or pick("test", false)
    or pick("phony", false)
    or (targets[1] and targets[1].name) or nil
end

return M
