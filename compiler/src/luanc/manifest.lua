-- Project manifests (NC4).
--
-- A manifest is a Lua file returning a table:
--
--   return {
--     name = "app",
--     main = "main.lua",              -- required entry, relative to the manifest
--     root = ".",                    -- module root (default: manifest directory)
--     modules = { "config", "plugins.a" }, -- extra modules, e.g. for dynamic require
--     assets = { "data.txt", { path = "img.png", name = "img" } },
--     output = "app",
--     optimize = 1,
--     mode = "strict",
--   }
--
-- Extra modules are compiled and registered even when no static
-- `require("literal")` reaches them, so `require(name)` can select them
-- at run time without any code generation at run time.  Assets become
-- modules whose value is the file's bytes as a Lua string
-- (`require("data.txt")`).
local M = {}

local function load_chunk(src, name, loader)
  local fn, err = loader(src, name)
  if not fn then return nil, err end
  return fn()
end

-- Evaluating a manifest is a build-time host activity, and the strict native
-- runtime deliberately has no `load` (L-026): the loader is injected by the
-- caller instead of being looked up here, so this module stays free of
-- dynamic-code dependencies.
function M.parse(source, path, loader)
  if not loader then
    return nil, tostring(path) .. ": manifest evaluation requires a Lua host with load()"
  end
  local ok, tbl, lerr = pcall(load_chunk, source, "@" .. tostring(path), loader)
  if not ok then return nil, tostring(tbl) end
  if tbl == nil then return nil, tostring(lerr) end
  if type(tbl) ~= "table" then
    return nil, tostring(path) .. ": manifest must return a table"
  end
  local dir = tostring(path):match("^(.*)[/\\][^/\\]*$") or "."
  if dir == "" then dir = "." end
  tbl.dir = dir
  tbl.main = tbl.main or "main.lua"
  if not tbl.main then return nil, "manifest has no 'main'" end
  if tbl.root then
    -- Relative roots are resolved against the manifest; absolute ones
    -- (POSIX, Windows drive or UNC) name a directory directly.
    local absolute = tostring(tbl.root):match("^[/\\]") or tostring(tbl.root):match("^%a:[/\\]")
    if not absolute then tbl.root = dir .. "/" .. tbl.root end
  else
    tbl.root = dir
  end
  tbl.output = tbl.output or (tbl.name or "app")
  return tbl
end

function M.load(path, loader)
  local f, err = io.open(path, "rb")
  if not f then return nil, err end
  local source = f:read("*a")
  f:close()
  return M.parse(source, path, loader)
end

-- Byte-exact Lua string literal that works on every host version.
function M.quote_bytes(s)
  local out = { '"' }
  for i = 1, #s do
    local b = s:byte(i)
    if b == 34 then out[#out + 1] = '\\"'
    elseif b == 92 then out[#out + 1] = "\\\\"
    elseif b == 10 then out[#out + 1] = "\\n"
    elseif b == 13 then out[#out + 1] = "\\r"
    elseif b >= 32 and b < 127 then out[#out + 1] = string.char(b)
    else out[#out + 1] = string.format("\\%03d", b) end
  end
  out[#out + 1] = '"'
  return table.concat(out)
end

-- Manifest assets as extra modules: require(name) returns the bytes.
function M.asset_modules(tbl, read_file)
  local mods = {}
  for _, item in ipairs(tbl.assets or {}) do
    local path, name
    if type(item) == "string" then
      path = item
      name = item
    else
      path = item.path
      name = item.name or item.path
    end
    if not path or not name then error("manifest asset needs a path", 0) end
    local bytes, err = read_file(tbl.dir .. "/" .. path)
    if not bytes then error("cannot read asset '" .. path .. "': " .. tostring(err), 0) end
    mods[#mods + 1] = {
      name = name,
      source = "return " .. M.quote_bytes(bytes) .. "\n",
      chunkname = "@asset:" .. path,
    }
  end
  for _, name in ipairs(tbl.modules or {}) do
    mods[#mods + 1] = { name = name, from_root = true }
  end
  return mods
end

return M
