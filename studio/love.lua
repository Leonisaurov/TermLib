-- Studio: LOVE Native project lifecycle helpers (experimental, opt-in).
--
-- A directory is a LOVE Native candidate when it carries the versioned
-- manifest (love.project.lua) or selects the framework in its xmake.lua.
-- Nothing is inferred from a lone main.lua: that is just a Lua file.
-- The helpers here create/configure the project and map Studio actions to
-- LuaMake's published LOVE commands; the build itself is run by LuaMake.

local util = require("termlib.util")

local M = {}

local function read(path)
  local file = io.open(path, "rb")
  if not file then return nil end
  local data = file:read("*a")
  file:close()
  return data
end

local function write(path, data)
  local file, err = io.open(path, "wb")
  if not file then return nil, err end
  file:write(data)
  file:close()
  return true
end

--- Why `dir` looks like a LOVE Native project, or nil.
function M.detect(dir)
  if util.exists(util.join(dir, "love.project.lua")) then return "love.project.lua" end
  local xmake = read(util.join(dir, "xmake.lua"))
  if xmake and xmake:find('set_framework%s*%(?%s*"love"') then
    return 'set_framework("love")'
  end
  return nil
end

local function quote(value)
  return '"' .. tostring(value):gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
end

--- Read the love_project{} settings back from xmake.lua (best effort).
function M.config(dir)
  local xmake = read(util.join(dir, "xmake.lua")) or ""
  local cfg = {}
  for _, key in ipairs({ "game", "engine", "sdk", "build_dir", "luanc" }) do
    cfg[key] = xmake:match(key .. '%s*=%s*"([^"]*)"')
  end
  return cfg
end

--- Configure (or rewrite) the LOVE Native framework block in xmake.lua.
-- Other targets or settings in the file are preserved after the block.
function M.configure(dir, desc)
  desc = desc or {}
  local fields = {}
  for _, key in ipairs({ "game", "engine", "sdk", "build_dir", "luanc" }) do
    local value = desc[key]
    if value ~= nil and value ~= "" then
      fields[#fields + 1] = "  " .. key .. " = " .. quote(value) .. ","
    end
  end
  local block = 'set_framework("love")\nlove_project {\n'
    .. table.concat(fields, "\n") .. "\n}\n"
  local existing = read(util.join(dir, "xmake.lua")) or ""
  existing = existing:gsub('set_framework%s*%(?%s*"love"%s*%)?%s*\r?\n?', '')
  existing = existing:gsub('love_project%s*{.-}%s*\r?\n?', '')
  existing = existing:gsub("^%s*\r?\n+", "")
  local content = existing ~= "" and (block .. "\n" .. existing) or block
  local ok, err = write(util.join(dir, "xmake.lua"), content)
  if not ok then error("cannot write xmake.lua: " .. tostring(err), 0) end
  return M.config(dir)
end

--- Create a new LOVE Native project (init --template love-native + SDK).
function M.create(dir, opts)
  opts = opts or {}
  local ok, love = pcall(require, "luamake.love")
  if not ok then
    error("love: the luamake LOVE front-end is unavailable: " .. tostring(love), 0)
  end
  local files = love.init_project(dir, { name = opts.name or "game" })
  M.configure(dir, {
    game = ".",
    engine = opts.engine or "deps/love",
    sdk = opts.sdk or "compiler/interop",
    build_dir = opts.build_dir or "build/love",
  })
  return files
end

--- LuaMake task for a Studio action in `dir`: LOVE Native projects use the
-- explicit `love <action>` tasks; other projects keep the conventional ones.
function M.task(dir, action)
  if action ~= "check" and action ~= "build" and action ~= "run"
    and action ~= "package" then
    return nil
  end
  if M.detect(dir) then return "love " .. action end
  if action == "build" then return "build" end
  if action == "run" then
    -- Ask LuaMake which target is runnable instead of assuming "hello":
    -- works for any conventional project, and still resolves a lone
    -- target("hello") fixture.
    local ok, project = pcall(function()
      return require("luamake.project").Project.new(dir, "xmake.lua"):load()
    end)
    if ok and project then
      local name = require("luamake.inspect").default_run(project)
      if name then return "run " .. name end
    end
    -- A broken/minimal xmake.lua still gives a useful first target name.
    local xmake = read(util.join(dir, "xmake.lua"))
    local first = xmake and xmake:match('target%s*%(%s*["\']([^"\']+)')
    if first then return "run " .. first end
    return "run"
  end
  return nil
end

--- Short description of the project for the status/output panel.
function M.describe(dir)
  local kind = M.detect(dir)
  if not kind then return nil end
  local cfg = M.config(dir)
  local parts = { "LOVE Native (" .. kind .. ", experimental)" }
  if cfg.sdk and cfg.sdk ~= "" then parts[#parts + 1] = "sdk=" .. cfg.sdk end
  if cfg.engine and cfg.engine ~= "" then parts[#parts + 1] = "engine=" .. cfg.engine end
  return table.concat(parts, " ")
end

return M
