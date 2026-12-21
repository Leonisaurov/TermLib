-- luamake: filesystem helpers shared by the project-script environment and
-- the package-definition sandbox.
--
-- Xmake's os.cp/os.mv/os.rm accept wildcard patterns ("*.h") and expand them
-- against the process directory; package recipes rely on it (stb installs its
-- headers with os.cp("*.h", ...)). The helpers here keep that behaviour in one
-- place so both environments agree.

local util = require("luamake.util")

local M = {}

local function expand(pattern)
  if tostring(pattern):find("[*?[]") then
    return require("luamake.glob").expand(".", pattern)
  end
  return { pattern }
end

local function each(pattern, what, fn)
  local list = expand(pattern)
  if #list == 0 and tostring(pattern):find("[*?[]") then
    error("os." .. what .. ": no files match " .. tostring(pattern), 3)
  end
  for _, item in ipairs(list) do fn(item) end
end

function M.cp(src, dst)
  local list = expand(src)
  if #list == 0 and tostring(src):find("[*?[]") then
    error("os.cp: no files match " .. tostring(src), 2)
  end
  if #list > 1 then util.mkdir_p(dst) end
  util.mkdir_p(util.is_dir(dst) and dst or util.dirname(dst))
  for _, source in ipairs(list) do
    if not util.exec("cp -R " .. util.shell_quote(source) .. " " .. util.shell_quote(dst)) then
      error("os.cp failed: " .. tostring(source) .. " -> " .. tostring(dst), 2)
    end
  end
end

function M.mv(src, dst)
  local list = expand(src)
  if #list == 0 and tostring(src):find("[*?[]") then
    error("os.mv: no files match " .. tostring(src), 2)
  end
  if #list > 1 then util.mkdir_p(dst) end
  util.mkdir_p(util.is_dir(dst) and dst or util.dirname(dst))
  for _, source in ipairs(list) do
    if not util.exec("mv " .. util.shell_quote(source) .. " " .. util.shell_quote(dst)) then
      error("os.mv failed: " .. tostring(source) .. " -> " .. tostring(dst), 2)
    end
  end
end

function M.rm(path)
  each(path, "rm", function(item) util.remove_all(item, ".") end)
end

function M.tryrm(path)
  for _, item in ipairs(expand(path)) do util.remove_all(item, ".") end
end

-- os.trycp: copy when the source exists, do nothing (false) when it does not.
function M.trycp(src, dst)
  local list = {}
  for _, item in ipairs(expand(src)) do
    if util.exists(item) then list[#list + 1] = item end
  end
  if #list == 0 then return false end
  if #list > 1 then util.mkdir_p(dst) end
  util.mkdir_p(util.is_dir(dst) and dst or util.dirname(dst))
  for _, source in ipairs(list) do
    if not util.exec("cp -R " .. util.shell_quote(source) .. " " .. util.shell_quote(dst)) then
      error("os.trycp failed: " .. tostring(source) .. " -> " .. tostring(dst), 2)
    end
  end
  return true
end

return M
