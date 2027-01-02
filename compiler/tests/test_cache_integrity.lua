local H = require("harness")
local cache = require("luanc.cache")

local function with_cache(fn)
  local getenv = os.getenv
  local base = (getenv("TMPDIR") or "/tmp"):gsub("/$", "")
  local dir = string.format("%s/luanc-cache-integrity-%d-%d", base,
    os.time(), math.random(1, 1000000000))
  local ok = os.execute("mkdir -p '" .. dir:gsub("'", "'\\''") .. "'")
  assert(ok == true or ok == 0, "cannot create cache test directory")
  os.getenv = function (key)
    if key == "LUANC_CACHE" then return dir end
    return getenv(key)
  end
  local ran, err = pcall(fn, dir)
  os.getenv = getenv
  os.execute("rm -rf '" .. dir:gsub("'", "'\\''") .. "'")
  if not ran then error(err, 0) end
end

local function write(path, data)
  local f = assert(io.open(path, "wb")); assert(f:write(data)); assert(f:close())
end

local function read(path)
  local f = assert(io.open(path, "rb")); local data = f:read("*a"); assert(f:close())
  return data
end

H.test("cache integrity: exact digest, corruption, legacy and output preservation", function ()
  with_cache(function (dir)
    local artifact, output = dir .. "/artifact", dir .. "/output"
    local bytes = "\127ELF" .. string.rep("x", 1024 * 1024)
    write(artifact, bytes)
    assert(cache.store("integrity", artifact), "store failed")
    local cached = assert(cache.fetch("integrity", "exe"), "fresh cache miss")
    write(output, "previous-output")
    assert(cache.restore(cached, output), "valid cache restore failed")
    H.eq(read(output), bytes, "restored artifact bytes")

    local changed = bytes:sub(1, 512) .. "Y" .. bytes:sub(514)
    write(cached, changed)
    H.eq(#changed, #bytes, "corrupt artifact size")
    H.eq(changed:sub(1, 4), "\127ELF", "corrupt artifact magic")
    H.eq(cache.fetch("integrity", "exe"), nil, "same-size corruption must miss")
    write(output, "sentinel")
    H.eq(cache.restore(cached, output), false, "corrupt restore must fail")
    H.eq(read(output), "sentinel", "corrupt restore preserves old output")

    local legacy = dir .. "/legacy.bin"
    write(legacy, "\127ELF" .. string.rep("z", 128))
    H.eq(cache.fetch("legacy", "exe"), nil, "legacy entry must miss")
    H.eq(read(legacy), "\127ELF" .. string.rep("z", 128), "legacy bytes preserved")
    local old_v2 = dir .. "/old.v2.bin"
    write(old_v2, "\127ELF" .. string.rep("q", 128))
    write(old_v2 .. ".sha256", "LNC-CACHE-2 132 " .. string.rep("0", 64) .. "\n")
    H.eq(cache.fetch("old", "exe"), nil, "pre-fix v2 entry must miss")
    H.eq(read(old_v2), "\127ELF" .. string.rep("q", 128), "pre-fix v2 bytes preserved")
  end)
end)

H.test("cache integrity: lookup rechecks mutations and pointer swaps at restore", function ()
  with_cache(function (dir)
    local artifact, output = dir .. "/artifact", dir .. "/output"
    local first = "\127ELF" .. string.rep("A", 4092)
    local second = "\127ELF" .. string.rep("B", 4092)
    write(artifact, first)
    assert(cache.store("race", artifact), "initial store failed")

    -- Mutate the digest-named blob after lookup, keeping its size and ELF
    -- header. Restore must detect the change and leave the destination alone.
    local candidate = assert(cache.fetch("race", "exe"), "candidate fetch failed")
    write(candidate, "\127ELF" .. string.rep("C", 4092))
    write(output, "old-output")
    H.eq(cache.restore(candidate, output, true), false, "post-lookup blob mutation rejected")
    H.eq(read(output), "old-output", "mutation rejection preserves destination")
    write(candidate, "\127ELF" .. string.rep("oversized", 8192))
    H.eq(cache.restore(candidate, output, true), false, "size mismatch rejected before restore")
    H.eq(read(output), "old-output", "size rejection preserves destination")

    -- Restore the first valid entry, then switch the pointer atomically by
    -- storing a same-size second artifact between lookup and restore.
    write(artifact, first)
    assert(cache.store("race", artifact), "first republish failed")
    local stale = assert(cache.lookup("race"), "first candidate missing")
    write(artifact, second)
    assert(cache.store("race", artifact), "pointer replacement failed")
    write(output, "sentinel")
    H.eq(cache.restore(stale, output, true), false, "stale pointer candidate rejected")
    H.eq(read(output), "sentinel", "stale pointer rejection preserves destination")

    local current = assert(cache.lookup("race"), "replacement candidate missing")
    H.eq(cache.restore(current, output, true), true, "current candidate restores")
    H.eq(read(output), second, "replacement artifact bytes")
  end)
end)

H.test("cache integrity: streaming is bounded and rejects oversized metadata", function ()
  with_cache(function (dir)
    local function bounded_read(path, fn)
      local raw_open, calls, bytes, max_read = io.open, 0, 0, 0
      io.open = function (open_path, mode)
        local f = raw_open(open_path, mode)
        if open_path ~= path or not f then return f end
        return {
          read = function (_, amount)
            assert(type(amount) == "number" and amount <= 65536,
              "cache artifact read must use a bounded numeric chunk")
            calls = calls + 1
            max_read = math.max(max_read, amount)
            local chunk = f:read(amount)
            bytes = bytes + #(chunk or "")
            return chunk
          end,
          seek = function (_, ...) return f:seek(...) end,
          close = function (_, ...) return f:close(...) end,
        }
      end
      local ok, result = pcall(fn)
      io.open = raw_open
      if not ok then error(result, 0) end
      return calls, bytes, max_read, result
    end

    local artifact, output = dir .. "/large-artifact", dir .. "/large-output"
    local f = assert(io.open(artifact, "wb"))
    local block = "\127ELF" .. string.rep("s", 65532)
    for _ = 1, 512 do assert(f:write(block)) end -- 32 MiB without a 32 MiB Lua string
    assert(f:close())

    collectgarbage("collect")
    local before_kb = collectgarbage("count")
    local calls, bytes, max_read, stored = bounded_read(artifact, function ()
      return cache.store("stream", artifact)
    end)
    assert(stored, "streamed store failed")
    H.ok(calls > 1 and max_read <= 65536, "store used bounded artifact reads")
    H.eq(bytes, 32 * 1024 * 1024, "store read exact artifact bytes")
    local candidate = assert(cache.lookup("stream"), "streamed lookup failed")
    calls, bytes, max_read = bounded_read(candidate, function ()
      return cache.restore(candidate, output, true)
    end)
    H.eq(calls > 1, true, "restore used multiple bounded reads")
    H.ok(max_read <= 65536, "restore read chunk bound")
    H.eq(bytes, 32 * 1024 * 1024, "restore read exact artifact bytes")
    collectgarbage("collect")
    local after_kb = collectgarbage("count")
    H.ok(after_kb - before_kb < 8192, "store/restore must not retain the whole 32 MiB artifact in Lua")
    local out = assert(io.open(output, "rb"))
    H.eq(out:seek("end"), 32 * 1024 * 1024, "streamed output size")
    H.eq(out:seek("set", 0) and out:read(4), "\127ELF", "streamed output magic")
    assert(out:close())

    local key, digest = "oversized", string.rep("0", 64)
    write(dir .. "/" .. key .. ".v3.ref",
      "LNC-CACHE-3 999999999999999999999999999999999999 " .. digest .. "\n")
    H.eq(cache.lookup(key), nil, "out-of-range size metadata is not a candidate")
    write(output, "preserve-me")
    local path = dir .. "/" .. key .. ".v3." .. digest .. ".bin"
    H.eq(cache.restore(path, output, true), false, "out-of-range size metadata rejected by restore")
    H.eq(read(output), "preserve-me", "oversized metadata preserves destination")

    -- A sparse file makes the boundary test cheap in both memory and disk
    -- blocks. Store must reject it from stat metadata before opening a cache
    -- stage or reading its contents.
    local sparse = dir .. "/oversized-sparse"
    local sf = assert(io.open(sparse, "wb"))
    assert(sf:seek("set", 1073741824))
    assert(sf:write("x"))
    assert(sf:close())
    local sparse_read = assert(io.open(sparse, "rb"))
    H.eq(sparse_read:seek("end"), 1073741825, "sparse source exceeds the documented cache bound")
    assert(sparse_read:close())
    H.eq(cache.store("sparse-too-large", sparse), nil,
      "oversized sparse source bypasses the cache without reading it")
    H.eq(cache.lookup("sparse-too-large"), nil,
      "oversized sparse source publishes no cache pointer")
  end)
end)

H.test("cache integrity: concurrent same-key publication is only a hit when complete", function ()
  with_cache(function (dir)
    local lua = os.getenv("LUA") or ((arg and arg[-1]) or "lua5.4")
    local cache_file = debug.getinfo(cache.key, "S").source:gsub("^@", "")
    local source_root = assert(cache_file:match("^(.*)/luanc/cache%.lua$"), "cannot locate luanc source root")
    local worker = dir .. "/worker.lua"
    write(worker, [[
      package.path = assert(os.getenv("LUANC_TEST_SRC")) .. "/?.lua;" .. package.path
      local cache = require("luanc.cache")
      local mode, key, first, second, output = arg[1], arg[2], arg[3], arg[4], arg[5]
      local function contents(path)
        local f = assert(io.open(path, "rb")); local s = f:read("*a"); f:close(); return s
      end
      if mode == "write" then
        assert(cache.store(key, first), "concurrent store failed")
      else
        for _ = 1, 80 do
          local hit = cache.lookup(key)
          if hit and cache.restore(hit, output) then
            local got = contents(output)
            assert(got == contents(first) or got == contents(second), "reader saw a partial or unknown artifact")
          end
        end
      end
    ]])
    local first, second = dir .. "/first", dir .. "/second"
    write(first, "\127ELF" .. string.rep("A", 256 * 1024))
    write(second, "\127ELF" .. string.rep("B", 256 * 1024))
    local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
    local commands = {}
    local workers = 4
    for i = 1, workers do
      commands[#commands + 1] = string.format(
        "(LUANC_CACHE=%s LUANC_TEST_SRC=%s %s %s write shared %s %s >%s 2>&1; echo $? >%s) &",
        q(dir), q(source_root), q(lua), q(worker), q(first), q(second), q(dir .. "/w" .. i .. ".log"), q(dir .. "/w" .. i .. ".status"))
    end
    for i = 1, 3 do
      commands[#commands + 1] = string.format(
        "(LUANC_CACHE=%s LUANC_TEST_SRC=%s %s %s read shared %s %s %s >%s 2>&1; echo $? >%s) &",
        q(dir), q(source_root), q(lua), q(worker), q(first), q(second), q(dir .. "/out" .. i), q(dir .. "/r" .. i .. ".log"), q(dir .. "/r" .. i .. ".status"))
    end
    local ok, why, code = os.execute(table.concat(commands, " ") .. " wait")
    assert(ok == true or ok == 0 or code == 0, "concurrent workers failed to start: " .. tostring(why or code))
    for i = 1, workers do H.eq(read(dir .. "/w" .. i .. ".status"):gsub("%s+", ""), "0", "writer status") end
    for i = 1, 3 do H.eq(read(dir .. "/r" .. i .. ".status"):gsub("%s+", ""), "0", "reader status") end
    local final = cache.fetch("shared", "exe")
    if final then
      local bytes = read(final)
      H.ok(bytes == read(first) or bytes == read(second), "published artifact is a complete writer value")
    end
    local pipe = assert(io.popen("find " .. q(dir) .. " -type d -name '*.tmp.*' -print", "r"))
    H.eq(pipe:read("*a"), "", "temporary publication directories cleaned")
    pipe:close()
  end)
end)

