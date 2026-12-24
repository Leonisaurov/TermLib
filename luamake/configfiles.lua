-- luamake: Xmake-style config file generation (add_configfiles).
--
-- Supported template syntax: ${NAME}, ${define NAME} and ${undefine NAME}.
-- With opt.onlycopy = true the matched files are copied unchanged, keeping
-- the directory structure written inside parentheses in the pattern, e.g.
-- "src/(resources/*.png)" copies each match to <configdir>/resources/<file>.

local util = require("luamake.util")
local glob = require("luamake.glob")

local M = {}

local function split_version(version)
  local major, minor, alter = tostring(version or ""):match("^(%d+)%.(%d+)%.?(%d*)")
  return major or "0", minor or "0", (alter ~= "" and alter) or "0"
end

local function config_vars(project)
  local vars = {}
  local assigned = project.effective_configvars and project:effective_configvars()
    or project.configvars or {}
  for name, value in pairs(assigned) do vars[name] = value end
  local toolchain = require("luamake.toolchain")
  vars.OS = toolchain.os():upper()
  vars.ARCH = toolchain.arch():upper()
  vars.PLAT = toolchain.os()
  vars.MODE = project:mode()
  vars.BUILDIR = project:option_value("builddir")
  vars.PROJECT_NAME = project.name or ""
  vars.VERSION = project.version or ""
  local major, minor, alter = split_version(project.version)
  vars.VERSION_MAJOR = major
  vars.VERSION_MINOR = minor
  vars.VERSION_ALTER = alter
  vars.VERSION_BUILD = project.version_build or "0"
  return vars
end

local function substitute(content, vars)
  content = content:gsub("%${define%s+([%w_%.%-]+)}", function(name)
    local value = vars[name]
    if value == nil or value == false then return "/* #undef " .. name .. " */" end
    if value == true then value = 1 end
    return "#define " .. name .. " " .. tostring(value)
  end)
  content = content:gsub("%${undefine%s+([%w_%.%-]+)}", function(name)
    return "/* #undef " .. name .. " */"
  end)
  content = content:gsub("%${([%w_%.%-]+)}", function(name)
    local value = vars[name]
    if value == nil or value == false then return "" end
    return tostring(value)
  end)
  return content
end

--- Generate every registered config file. Returns the number written.
function M.generate(project)
  local entries = project.configfiles or {}
  if #entries == 0 then return 0 end
  local vars = config_vars(project)
  local written = 0
  for _, entry in ipairs(entries) do
    local pattern = entry.pattern
    local opt = entry.opt or {}
    local configdir = project:expand(project.configdir or project:option_value("builddir") .. "/.gens")
    local base = entry.scriptdir or project.rootdir
    local paren = pattern:find("%(")
    local glob_pattern = pattern
    local strip_prefix = ""
    local inner_prefix = ""
    if paren then
      local head = pattern:sub(1, paren - 1)
      local inner, tail = pattern:sub(paren + 1):match("^(.-)%)(.*)$")
      glob_pattern = head .. inner .. tail
      strip_prefix = head
      inner_prefix = inner:match("^(.-)[*?[]") or ""
    end
    local matches = glob.expand(base, glob_pattern)
    if #matches == 0 then
      require("luamake.log").warn("add_configfiles: no file matches " .. pattern)
    end
    for _, file in ipairs(matches) do
      local rel
      if paren then
        rel = file:sub(#strip_prefix + 1)
      else
        rel = util.basename(file):gsub("%.in$", "")
      end
      local dest = util.join(configdir, rel)
      util.mkdir_p(util.dirname(dest))
      if opt.onlycopy then
        local data = assert(util.read_file(util.join(base, file)), "cannot read " .. file)
        util.write_file_if_changed(dest, data)
      else
        local data = assert(util.read_file(util.join(base, file)), "cannot read " .. file)
        util.write_file_if_changed(dest, substitute(data, vars))
      end
      written = written + 1
    end
  end
  if written > 0 then
    local configdir = project:expand(project.configdir or project:option_value("builddir") .. "/.gens")
    local present = false
    for _, dir in ipairs(project.includedirs) do
      if dir == configdir then present = true end
    end
    if not present then project.includedirs[#project.includedirs + 1] = configdir end
  end
  return written
end

M.substitute = substitute

return M
