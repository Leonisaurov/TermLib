-- Validation and symbol naming for opt-in link-time native C modules.
local M = {}

function M.parse(spec)
  if type(spec) ~= "string" then return nil, "expected NAME=LIBRARY" end
  local name, path = spec:match("^([^=]+)=(.+)$")
  if not name or not name:match("^[A-Za-z_][A-Za-z0-9_]*$") then
    return nil, "module name must be a C identifier followed by =LIBRARY"
  end
  if path == "" or path:find("%z") then return nil, "library path is empty or invalid" end
  return { name = name, path = path }
end

function M.symbol(name)
  return "lnc_native_module_" .. name .. "_v1"
end

function M.validate(modules, mode, emit, shared)
  if not modules or #modules == 0 then return end
  if mode ~= "strict" or shared or (emit and emit ~= "exe") then
    error("--native-module is supported only for strict AOT executables", 0)
  end
  local seen = {}
  for _, module in ipairs(modules) do
    if type(module) ~= "table" or type(module.name) ~= "string" or
       not module.name:match("^[A-Za-z_][A-Za-z0-9_]*$") or
       type(module.path) ~= "string" or module.path == "" or module.path:find("%z") then
      error("invalid native module; expected NAME=LIBRARY", 0)
    end
    if seen[module.name] then error("duplicate native module '" .. module.name .. "'", 0) end
    seen[module.name] = true
  end
end

return M
