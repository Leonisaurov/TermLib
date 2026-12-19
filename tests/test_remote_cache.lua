-- Tests for the optional remote object cache: luamake/remote.lua (envelope,
-- transports, limits) and its integration in luamake/objcache.lua (index,
-- validated download, publication). The HTTP tests use a local server and
-- are skipped, with a reason, when python3 or curl is absent.
local t = require("harness")
local util = require("luamake.util")
local objcache = require("luamake.objcache")
local remote = require("luamake.remote")

local ROOT = t.root or "."
local RUN_ID = tostring({}):match("0x(%x+)") or tostring(os.time())

local function fixture(name)
  return util.join(ROOT, "build/tests/remote/run-" .. RUN_ID, name)
end

local function has(tool)
  return util.exec("command -v " .. tool .. " >/dev/null 2>&1")
end

-- One entry with an object and a depfile, stored in `cache` and indexed.
local function make_entry(base, cache, identity, approx)
  local obj = util.join(base, "hello.o")
  local dep = util.join(base, "hello.o.d")
  util.write_file(obj, "object bytes for " .. identity)
  util.write_file(dep, "hello.c: /usr/include/stdio.h\n")
  assert(cache:store(identity, obj, dep))
  cache:link_index(approx, identity)
  return obj, dep
end

t.describe("remote object cache", function()
  t.it("round-trips an entry through a directory remote", function()
    local base = fixture("dir")
    util.remove_all(base, ROOT)
    local remote_dir = util.join(base, "remote")
    local cache_a = objcache.new{ root = util.join(base, "cache-a"),
      remote = remote.new{ base = remote_dir } }
    local cache_b = objcache.new{ root = util.join(base, "cache-b"),
      remote = remote.new{ base = remote_dir } }
    local identity = cache_a:identity({ "test", "unit" })
    local approx = cache_a:approx_identity({ "test" })
    local _, dep = make_entry(base, cache_a, identity, approx)
    t.ok(cache_a:remote_publish(identity), "published")
    t.ok(cache_a:remote_push_index(approx, identity), "index published")

    -- A cold checkout has no local index: the remote one is the only lead.
    t.eq(#cache_b:candidates(approx), 0)
    t.eq(cache_b:remote_pull_index(approx), 1)
    t.eq(#cache_b:candidates(approx), 1)
    t.ok(cache_b:remote_fetch(identity, true), "fetched")
    local out = util.join(base, "restored.o")
    local out_dep = util.join(base, "restored.o.d")
    t.ok(cache_b:restore(identity, out, out_dep), "restored")
    t.eq(util.read_file(out), "object bytes for " .. identity)
    t.eq(util.read_file(out_dep), util.read_file(dep))
  end)

  t.it("rejects a corrupted remote artifact", function()
    local base = fixture("corrupt")
    util.remove_all(base, ROOT)
    local remote_dir = util.join(base, "remote")
    local cache_a = objcache.new{ root = util.join(base, "cache-a"),
      remote = remote.new{ base = remote_dir } }
    local cache_b = objcache.new{ root = util.join(base, "cache-b"),
      remote = remote.new{ base = remote_dir } }
    local identity = cache_a:identity({ "corrupt" })
    local approx = cache_a:approx_identity({ "corrupt" })
    make_entry(base, cache_a, identity, approx)
    cache_a:remote_publish(identity)
    local path = util.join(remote_dir, remote.entry_path(identity))
    local envelope = remote.decode(util.read_file(path))
    local tampered = envelope.data:gsub("^o", "X")
    t.eq(#tampered, #envelope.data)
    util.write_file(path, remote.encode(identity, envelope.meta, tampered, envelope.dep))
    t.not_ok(cache_b:remote_fetch(identity, true), "a corrupted artifact was accepted")
    t.not_ok(cache_b:has(identity), "the corrupted entry reached the local cache")
  end)

  t.it("rejects an entry published under another identity", function()
    local base = fixture("identity")
    util.remove_all(base, ROOT)
    local remote_dir = util.join(base, "remote")
    local cache = objcache.new{ root = util.join(base, "cache-a"),
      remote = remote.new{ base = remote_dir } }
    local identity = cache:identity({ "wanted" })
    local other = cache:identity({ "other" })
    make_entry(base, cache, other, cache:approx_identity({ "other" }))
    cache:remote_publish(other)
    -- Copy the valid envelope of `other` to the name of `wanted`.
    util.write_file(util.join(remote_dir, remote.entry_path(identity)),
      util.read_file(util.join(remote_dir, remote.entry_path(other))))
    t.not_ok(cache:remote_fetch(identity, true), "identity mismatch accepted")
  end)

  t.it("enforces the configured size limit", function()
    local base = fixture("limit")
    util.remove_all(base, ROOT)
    local small = remote.new{ base = util.join(base, "remote"), max_bytes = 16 }
    t.not_ok(small:put("x/y", string.rep("a", 32)), "an oversized object was written")
    t.ok(small:put("x/y", "tiny"), "a small object was written")
    t.eq(small:get("x/y"), "tiny")
  end)

  t.it("never contacts an offline remote", function()
    local base = fixture("offline")
    util.remove_all(base, ROOT)
    local off = remote.new{ base = "http://127.0.0.1:1/", offline = true }
    t.not_ok(off:get("entries/aa/x.entry"), "offline get")
    t.not_ok(off:put("entries/aa/x.entry", "data"), "offline put")
    t.eq(off.stats.gets, 0, "an offline remote ran a transfer")
  end)

  t.it("a dead HTTP endpoint is a counted miss, not a failure", function()
    if not has("curl") then t.skip("curl is not installed") end
    local base = fixture("dead-http")
    util.remove_all(base, ROOT)
    local dead = remote.new{ base = "http://127.0.0.1:1/", timeout = 2,
      tmpdir = util.join(base, "tmp") }
    local text, reason = dead:get("entries/aa/x.entry")
    t.eq(text, nil)
    t.ok(reason == "error" or reason == "miss", "reason " .. tostring(reason))
    -- the first transport error opens the circuit: no second timeout
    local attempts = dead.stats.gets
    t.eq(dead:get("entries/bb/y.entry"), nil)
    t.eq(dead.stats.gets, attempts, "the unreachable remote was contacted again")
    -- the whole cache lookup still returns a clean miss
    local cache = objcache.new{ root = util.join(base, "cache"), remote = dead }
    t.not_ok(cache:remote_fetch(cache:identity({ "x" }), true))
  end)

  t.it("round-trips through a real HTTP server", function()
    if not has("curl") then t.skip("curl is not installed") end
    if not has("python3") then t.skip("python3 is not installed for the test server") end
    local base = fixture("http")
    util.remove_all(base, ROOT)
    local docroot = util.join(base, "remote")
    util.mkdir_p(docroot)
    local server = util.join(base, "server.py")
    util.write_file(server, [[
import http.server, os, sys
root = sys.argv[1]
class Handler(http.server.BaseHTTPRequestHandler):
    def _path(self):
        return os.path.join(root, self.path.lstrip('/'))
    def do_GET(self):
        path = self._path()
        if not os.path.isfile(path):
            self.send_error(404); return
        data = open(path, 'rb').read()
        self.send_response(200); self.send_header('Content-Length', str(len(data)))
        self.end_headers(); self.wfile.write(data)
    def do_PUT(self):
        path = self._path()
        os.makedirs(os.path.dirname(path), exist_ok=True)
        data = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        open(path, 'wb').write(data)
        self.send_response(201); self.end_headers()
    def log_message(self, *args):
        pass
http.server.HTTPServer(('127.0.0.1', int(sys.argv[2])), Handler).serve_forever()
]])
    local port = 47000 + (tonumber(RUN_ID:sub(-3), 16) or 0) % 1000
    local pipe = io.popen("python3 " .. util.shell_quote(server) .. " "
      .. util.shell_quote(docroot) .. " " .. port .. " >/dev/null 2>&1 & echo $!")
    local server_pid = ((pipe and pipe:read("*a") or ""):gsub("%s", ""))
    if pipe then pipe:close() end
    local function stop()
      if server_pid and server_pid ~= "" then util.exec("kill " .. server_pid .. " 2>/dev/null") end
    end
    local ready = false
    for _ = 1, 100 do
      -- Any HTTP answer means the server is up: the docroot is empty, so the
      -- root itself is a 404 and -f would never succeed.
      if has("curl") and util.exec("curl -sS --max-time 1 -o /dev/null http://127.0.0.1:"
        .. port .. "/ 2>/dev/null") then
        ready = true
        break
      end
      util.exec("sleep 0.05")
    end
    if not ready then
      stop()
      t.skip("the local HTTP server did not start")
    end
    local ok, err = pcall(function()
      local cache_a = objcache.new{ root = util.join(base, "cache-a"),
        remote = remote.new{ base = "http://127.0.0.1:" .. port .. "/",
          tmpdir = util.join(base, "tmp") } }
      local cache_b = objcache.new{ root = util.join(base, "cache-b"),
        remote = remote.new{ base = "http://127.0.0.1:" .. port .. "/",
          tmpdir = util.join(base, "tmp") } }
      local identity = cache_a:identity({ "http" })
      local approx = cache_a:approx_identity({ "http" })
      make_entry(base, cache_a, identity, approx)
      t.ok(cache_a:remote_publish(identity), "published over HTTP")
      t.ok(cache_a:remote_push_index(approx, identity), "index published over HTTP")
      t.eq(cache_b:remote_pull_index(approx), 1)
      t.ok(cache_b:remote_fetch(identity, true), "fetched over HTTP")
      t.ok(cache_b:has(identity), "the fetched entry is in the local cache")
    end)
    stop()
    if not ok then error(err) end
  end)
end)
