-- LOVE Native project tool.
--
--   lua5.4 compiler/interop/tools/love_native_cli.lua init <dir> [--name N]
--   lua5.4 compiler/interop/tools/love_native_cli.lua check <manifest> --love <love-src>
--   lua5.4 compiler/interop/tools/love_native_cli.lua registry <manifest> --love <love-src> --out <file>
--
-- `init` writes a small but complete project: a manifest, a playable game
-- with a sprite drawn procedurally, a worker thread and a README that says
-- what to do next.  `check` validates the manifest and proves the registry is
-- deterministic; `registry` is the generator itself.
--
-- The final developer surface is LuaMake's (`luamake init --template
-- love-native`, `luamake build`, ...): this tool is the LOVE Native half of
-- that contract (LUAMAKE_LOVE.md), usable on its own today.

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local repo = here .. "/../../.."
local cli = { here = here, repo = repo }

local function usage()
  io.stderr:write([[
usage: love_native_cli.lua <command> [options]

  init <dir> [--name N]           write a new LOVE Native project
  check <manifest> --love <src>   validate it (and the registry determinism)
  registry <manifest> --love <src> --out <file>
                                 generate the AOT registry C file
]])
  os.exit(2)
end

local function fail(fmt, ...)
  io.stderr:write("love_native: " .. string.format(fmt, ...) .. "\n")
  os.exit(1)
end

local function parse(argv)
  local pos, opts = {}, {}
  local i = 1
  while i <= #argv do
    local a = argv[i]
    local key, val = a:match("^(%-%-[%w%-]+)=(.*)$")
    if key then
      opts[key:sub(3)] = val
    elseif a:match("^%-%-") then
      opts[a:sub(3)] = argv[i + 1]; i = i + 1
    else
      pos[#pos + 1] = a
    end
    i = i + 1
  end
  return pos, opts
end

local function shquote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function writefile(path, text)
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
end

local function mkdir(path)
  local ok = os.execute("mkdir -p " .. shquote(path))
  return ok == true or ok == 0
end

local MAIN_TEMPLATE = [[
-- A LOVE Native starter: it runs in conventional LOVE and is compiled ahead
-- of time by LuaNC.  Every value is native code; the game ships no Lua source.
local player = { x = 320, y = 240, speed = 220, hue = 0.55 }
local stars = {}
for i = 1, 60 do
  stars[i] = { x = math.random(640), y = math.random(480), s = math.random() * 2 + 0.5 }
end

function love.load()
  love.window.setTitle("%NAME%")
  love.graphics.setBackgroundColor(0.04, 0.05, 0.09)
end

function love.update(dt)
  local dx, dy = 0, 0
  if love.keyboard.isDown("left", "a") then dx = dx - 1 end
  if love.keyboard.isDown("right", "d") then dx = dx + 1 end
  if love.keyboard.isDown("up", "w") then dy = dy - 1 end
  if love.keyboard.isDown("down", "s") then dy = dy + 1 end
  player.x = math.max(10, math.min(630, player.x + dx * player.speed * dt))
  player.y = math.max(10, math.min(470, player.y + dy * player.speed * dt))
  player.hue = (player.hue + dt * 0.08) % 1
  for _, st in ipairs(stars) do
    st.y = (st.y + st.s * 12 * dt) % 480
  end
end

function love.draw()
  for _, st in ipairs(stars) do
    love.graphics.setColor(1, 1, 1, 0.35 + st.s * 0.2)
    love.graphics.circle("fill", st.x, st.y, st.s)
  end
  local r, g, b = love.math.colorFromBytes(
    math.floor(127 + 120 * math.cos(player.hue * 6.28)),
    math.floor(127 + 120 * math.cos(player.hue * 6.28 + 2.1)),
    math.floor(127 + 120 * math.cos(player.hue * 6.28 + 4.2)))
  love.graphics.setColor(r, g, b)
  love.graphics.circle("fill", player.x, player.y, 14)
  love.graphics.setColor(1, 1, 1)
  love.graphics.print(("%NAME% - arrows move, escape quits"):format(love.timer.getFPS()), 12, 12)
end

function love.keypressed(key)
  if key == "escape" then love.event.quit() end
end
]]

local WORKER_TEMPLATE = [[
-- Example of a thread body: it is a module compiled ahead of time and run in
-- its own engine state (love.thread).  Channels arrive as arguments.
local n = ...
local out = ...
local total = 0
for i = 1, n do total = total + i * i end
out:push(total)
]]

local README_TEMPLATE = [[
# %NAME%

A LOVE Native project: LOVE runs the game, LuaNC compiles the Lua ahead of
time, and the executable carries native code only (no Lua interpreter,
LuaJIT or bytecode).

## Build and run

    # the AOT registry, then the engine (needs the LOVE source tree)
    lua5.4 <sdk>/tools/love_native_cli.lua check love.project.lua --love <love-src>
    lua5.4 <sdk>/tools/love_native_cli.lua registry love.project.lua \
        --love <love-src> --out build/love_aot.c

With LuaMake, the same steps are `luamake build`, `luamake run` and
`luamake package` (the LOVE rules are described in LUAMAKE_LOVE.md).

## What is here

- `love.project.lua` - the manifest: entry point, modules, assets, engine
  identity, target.
- `main.lua` - the game.
- `worker.lua` - a thread body, compiled into the executable like the game.

In conventional LOVE, `love .` runs the same sources.
]]

local MANIFEST_TEMPLATE = [[
-- LOVE Native project manifest (format 1).  See LUAMAKE_LOVE.md.
return {
  format = "luanc-love-project",
  version = 1,
  name = "%NAME%",
  entry = "main.lua",
  -- Pinned: a new .lua in this directory must not silently join the build.
  modules = { "main.lua", "worker.lua" },
  assets = {},
  engine = {
    love = "11.5",
    love_commit = "6eb8d546736d5915a8b5af30b2cf33456dfdcb1a",
    snippets = "auto",
  },
  runtime = { mode = "strict" },
  target = { os = "linux", arch = "x86_64" },
  optimize = 1,
}
]]

local function cmd_init(pos, opts)
  local dir = pos[1] or fail("init needs a directory")
  -- The manifest name is an identifier ([A-Za-z0-9_-.]); anything else is
  -- replaced so `init --name "My Game"` works.
  local name = (opts.name or dir:match("([^/]+)$") or "game"):gsub("[^%w_%-%.]", "_")
  mkdir(dir)
  local function sub(text) return (text:gsub("%%NAME%%", name)) end
  writefile(dir .. "/love.project.lua", sub(MANIFEST_TEMPLATE))
  writefile(dir .. "/main.lua", sub(MAIN_TEMPLATE))
  writefile(dir .. "/worker.lua", WORKER_TEMPLATE)
  writefile(dir .. "/README.md", sub(README_TEMPLATE))
  io.write(string.format("created %s: love.project.lua, main.lua, worker.lua, README.md\n", dir))
end

local function love_aot(args)
  -- Run the generator with the interpreter running this tool ("lua" in CI,
  -- "lua5.4" elsewhere), never a hard-coded name.
  local lua = os.getenv("LUA") or (arg and arg[-1]) or "lua"
  local cmd = table.concat({
    shquote(lua), shquote(here .. "/love_aot.lua"), args,
  }, " ")
  local ok, why, code = os.execute(cmd)
  if ok ~= true and ok ~= 0 then
    fail("love_aot failed (exit %s)", tostring(code or why))
  end
end

local function cmd_check(pos, opts)
  local manifest = pos[1] or fail("check needs a manifest")
  local love = opts.love or fail("check needs --love <love-src>")
  local out = (os.getenv("TMPDIR") or ".") .. "/love-registry-check-" .. tostring(os.time()) .. ".c"
  love_aot(string.format("--love %s --manifest %s --out %s", shquote(love), shquote(manifest), shquote(out)))
  local first = io.open(out, "rb"):read("*a")
  love_aot(string.format("--love %s --manifest %s --out %s", shquote(love), shquote(manifest), shquote(out)))
  local second = io.open(out, "rb"):read("*a")
  os.remove(out)
  if first ~= second then fail("the registry is not deterministic for %s", manifest) end
  io.write(string.format("%s: manifest valid, registry deterministic (%d bytes)\n",
    manifest, #first))
end

local function cmd_registry(pos, opts)
  local manifest = pos[1] or fail("registry needs a manifest")
  local love = opts.love or fail("registry needs --love <love-src>")
  local out = opts.out or fail("registry needs --out <file>")
  love_aot(string.format("--love %s --manifest %s --out %s", shquote(love), shquote(manifest), shquote(out)))
  io.write("wrote " .. out .. "\n")
end

local pos, opts = parse({ (table.unpack or unpack)(arg, 1) })
local command = table.remove(pos, 1)
if command == "init" then cmd_init(pos, opts)
elseif command == "check" then cmd_check(pos, opts)
elseif command == "registry" then cmd_registry(pos, opts)
else usage() end
