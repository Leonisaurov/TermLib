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

  t.it("HMAC-SHA256 matches the RFC 4231 vectors", function()
    local sha = require("luamake.sha256")
    t.eq(sha.hmac_sha256(string.rep(string.char(0x0b), 20), "Hi There"),
      "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7")
    t.eq(sha.hmac_sha256("Jefe", "what do ya want for nothing?"),
      "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
  end)

  t.it("authenticates entries when both sides share a secret", function()
    local base = fixture("auth")
    util.remove_all(base, ROOT)
    local remote_dir = util.join(base, "remote")
    local secret = "correct horse battery staple"
    local cache_a = objcache.new{ root = util.join(base, "cache-a"),
      remote = remote.new{ base = remote_dir, secret = secret } }
    local cache_b = objcache.new{ root = util.join(base, "cache-b"),
      remote = remote.new{ base = remote_dir, secret = secret } }
    local identity = cache_a:identity({ "signed" })
    local approx = cache_a:approx_identity({ "signed" })
    make_entry(base, cache_a, identity, approx)
    t.ok(cache_a:remote_publish(identity), "published")
    t.ok(cache_a:remote_push_index(approx, identity), "index published")
    t.eq(cache_b:remote_pull_index(approx), 1)
    t.ok(cache_b:remote_fetch(identity, true), "authenticated fetch")
    t.ok(cache_b:has(identity), "the authenticated entry is in the local cache")
    local report = cache_b.remote:report()
    t.ok(report:find("authenticated", 1, true) ~= nil, report)
  end)

  t.it("rejects an unsigned entry when a secret is configured", function()
    local base = fixture("auth-unsigned")
    util.remove_all(base, ROOT)
    local remote_dir = util.join(base, "remote")
    local unsigned = objcache.new{ root = util.join(base, "cache-a"),
      remote = remote.new{ base = remote_dir } }
    local signed = objcache.new{ root = util.join(base, "cache-b"),
      remote = remote.new{ base = remote_dir, secret = "the secret" } }
    local identity = unsigned:identity({ "legacy" })
    make_entry(base, unsigned, identity, unsigned:approx_identity({ "legacy" }))
    unsigned:remote_publish(identity)
    t.not_ok(signed:remote_fetch(identity, true), "an unsigned entry was accepted")
    t.eq(signed.remote.stats.auth_failures, 1)
  end)

  t.it("rejects a forged entry whose metadata is internally consistent", function()
    local base = fixture("auth-forged")
    util.remove_all(base, ROOT)
    local remote_dir = util.join(base, "remote")
    local secret = "the real secret"
    local cache = objcache.new{ root = util.join(base, "cache-a"),
      remote = remote.new{ base = remote_dir, secret = secret } }
    local identity = cache:identity({ "forged" })
    local approx = cache:approx_identity({ "forged" })
    make_entry(base, cache, identity, approx)
    cache:remote_publish(identity)
    local path = util.join(remote_dir, remote.entry_path(identity))
    local envelope = assert(remote.decode(util.read_file(path), secret))
    -- The attacker controls data AND metadata hashes, but not the secret.
    local forged_data = "evil object"
    local meta = envelope.meta
      :gsub("artifact%-size=%d+", "artifact-size=" .. #forged_data)
      :gsub("artifact%-fast=[0-9a-f]+",
        "artifact-fast=" .. require("luamake.cache").hash(forged_data))
      :gsub("artifact%-sha256=[0-9a-f]+",
        "artifact-sha256=" .. require("luamake.sha256").sha256(forged_data))
    util.write_file(path, remote.encode(identity, meta, forged_data, envelope.dep, "guessed"))
    local decoded, reason = remote.decode(util.read_file(path), secret)
    t.eq(decoded, nil)
    t.eq(reason, "bad mac")
    t.not_ok(cache:remote_fetch(identity, true), "the forged entry was accepted")
  end)

  t.it("ignores forged index lines", function()
    local approx = string.rep("a", 64)
    local id_ok = string.rep("1", 64)
    local id_bad = string.rep("2", 64)
    local text = remote.index_encode(approx, id_ok, "s") .. "\n"
      .. id_bad .. " " .. string.rep("3", 64) .. "\n" -- wrong tag
      .. id_bad .. "\n" -- legacy untagged
    local ids = remote.index_parse(approx, text, "s")
    t.eq(#ids, 1)
    t.eq(ids[1], id_ok)
    -- Without a secret there is nothing to verify: every well-formed line is
    -- read (this is the documented integrity-only mode).
    t.eq(#remote.index_parse(approx, text, nil), 3)
  end)

  t.it("expires and budgets a directory remote", function()
    local base = fixture("gc")
    util.remove_all(base, ROOT)
    local dir = util.join(base, "remote")
    util.mkdir_p(util.join(dir, "entries/aa"))
    util.write_file(util.join(dir, "entries/aa/old.entry"), string.rep("o", 100))
    util.write_file(util.join(dir, "entries/aa/new.entry"), string.rep("n", 200))
    local stamped = util.exec("touch -d '2020-01-01 00:00:00' "
      .. util.shell_quote(util.join(dir, "entries/aa/old.entry")) .. " 2>/dev/null")
    if not stamped then t.skip("touch -d is not available") end
    local stats = remote.remote_stats(dir)
    t.eq(stats.objects, 2)
    t.eq(stats.bytes, 300)
    -- Expiry: only the 2020 object is older than a day.
    local result = assert(remote.gc_directory(dir, { max_age = 86400 }))
    t.eq(result.removed, 1)
    t.eq(result.freed, 100)
    t.ok(util.exists(util.join(dir, "entries/aa/new.entry")), "the fresh object was removed")
    t.not_ok(util.exists(util.join(dir, "entries/aa/old.entry")), "the expired object survived")
    -- Budget: keep at most 50 bytes.
    util.write_file(util.join(dir, "entries/aa/more.entry"), string.rep("m", 100))
    local budgeted = assert(remote.gc_directory(dir, { budget = 50 }))
    t.eq(budgeted.remaining <= 50, true, "budget remaining " .. tostring(budgeted.remaining))
    t.eq(remote.remote_stats(dir).objects, 0)
  end)

  t.it("compares HMAC tags without an early exit", function()
    local sha = require("luamake.sha256")
    t.ok(sha.secure_equals("abc", "abc"))
    t.not_ok(sha.secure_equals("abc", "abd"))
    t.not_ok(sha.secure_equals("abc", "ab"), "a prefix is not equal")
    t.not_ok(sha.secure_equals("ab", "abc"))
    t.not_ok(sha.secure_equals("", "a"))
    t.ok(sha.secure_equals("", ""))
    t.not_ok(sha.secure_equals(nil, "a"))
  end)

  t.it("keeps the secret and URL credentials out of descriptions and reports", function()
    local base = fixture("redact")
    local r = remote.new{ base = "https://user:token@example.com/cache",
      secret = "super-secret-value", tmpdir = util.join(base, "tmp") }
    t.not_contains(r:describe(), "token")
    t.not_contains(r:describe(), "user")
    t.contains(r:describe(), "***@example.com/cache")
    t.not_contains(r:report(), "super-secret-value")
    t.not_contains(r:describe(), "super-secret-value")
  end)

  t.it("isolates caches with different secrets", function()
    local base = fixture("auth-isolation")
    util.remove_all(base, ROOT)
    local remote_dir = util.join(base, "remote")
    local cache_a = objcache.new{ root = util.join(base, "cache-a"),
      remote = remote.new{ base = remote_dir, secret = "secret a" } }
    local cache_b = objcache.new{ root = util.join(base, "cache-b"),
      remote = remote.new{ base = remote_dir, secret = "secret b" } }
    local identity = cache_a:identity({ "isolated" })
    local approx = cache_a:approx_identity({ "isolated" })
    make_entry(base, cache_a, identity, approx)
    t.ok(cache_a:remote_publish(identity), "published")
    t.ok(cache_a:remote_push_index(approx, identity), "index published")
    t.not_ok(cache_b:remote_fetch(identity, true), "another secret accepted the entry")
    t.eq(cache_b:remote_pull_index(approx), 0)
    t.ok(cache_b.remote.stats.auth_failures >= 1, "the rejection is counted")
  end)
end)
