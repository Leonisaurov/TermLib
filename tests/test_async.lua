-- termlib.async: background jobs, streaming output, cancellation, timeouts.
local t = require("harness")
local async = require("termlib.async")

-- Poll a job until it exits (bounded so a bug fails instead of hanging).
local function settle(job, limit)
  local polls = 0
  while true do
    local state, code = job:poll()
    if state == "exited" then return code end
    polls = polls + 1
    if polls > (limit or 400) then error("job did not finish") end
    async.sleep(0.01)
  end
end

t.describe("async", function()
  t.it("runs a command and captures stdout and the exit code", function()
    local result = async.spawn("printf 'hello'", {}):collect()
    t.eq(result.code, 0)
    t.eq(result.stdout, "hello")
    t.eq(result.stderr, "")
  end)

  t.it("reports a non-zero exit code", function()
    local result = async.spawn("exit 3", {}):collect()
    t.eq(result.code, 3)
  end)

  t.it("captures stderr separately", function()
    local result = async.spawn("printf out; printf err >&2", {}):collect()
    t.eq(result.stdout, "out")
    t.eq(result.stderr, "err")
  end)

  t.it("reports a missing command as 127", function()
    local result = async.spawn("this-command-does-not-exist-xyz", {}):collect()
    t.eq(result.code, 127)
  end)

  t.it("honours cwd and env", function()
    local dir = os.getenv("TMPDIR") or "/tmp"
    local job = async.spawn("printf '%s:%s' \"$PWD\" \"$TERMLIB_TEST_VAR\"", {
      cwd = dir, env = { TERMLIB_TEST_VAR = "value with spaces" },
    })
    local result = job:collect()
    t.eq(result.code, 0)
    t.contains(result.stdout, dir)
    t.contains(result.stdout, "value with spaces")
  end)

  t.it("streams output incrementally", function()
    local updates, seen = 0, {}
    local job = async.spawn("printf a; sleep 0.25; printf b; sleep 0.25; printf c", {
      on_output = function(j, stdout)
        updates = updates + 1
        seen[#seen + 1] = stdout
      end,
    })
    settle(job)
    t.ok(updates >= 2, "expected incremental updates, got " .. updates)
    t.eq(job:stdout(), "abc")
    t.eq(seen[#seen], "abc")
    job:cleanup()
  end)

  t.it("cancels a long-running job promptly", function()
    local job = async.spawn("sleep 30", {})
    async.sleep(0.05)
    job:cancel()
    local started = os.time()
    settle(job)
    t.ok(os.time() - started <= 5, "cancellation took too long")
    t.ok(job.cancelled)
    job:cleanup()
  end)

  t.it("enforces a timeout", function()
    local job = async.spawn("sleep 30", { timeout_ms = 300, interval_ms = 100 })
    settle(job)
    t.ok(job.timed_out, "expected the job to time out")
    t.ok(job.cancelled)
    job:cleanup()
  end)

  t.it("bounds the captured output", function()
    local job = async.spawn("yes termlib | head -c 20000", { max_output_bytes = 1000 })
    settle(job)
    t.ok(job.truncated, "expected truncation")
    t.ok(#job:stdout() <= 1100, "output not bounded: " .. #job:stdout())
    t.contains(job:stdout(), "[output truncated]")
    job:cleanup()
  end)

  t.it("accepts only a complete integer as a status", function()
    t.eq(async.parse_status("0\n"), 0)
    t.eq(async.parse_status("143"), 143)
    t.eq(async.parse_status(""), nil)
    t.eq(async.parse_status("1"), 1)
    t.eq(async.parse_status("x"), nil)
    t.eq(async.parse_status(nil), nil)
  end)

  t.it("runs several jobs through a pool with slots", function()
    local jobs = async.new{ max_jobs = 1 }
    local first = jobs:run("printf one")
    t.ok(first)
    local second, reason = jobs:run("printf two")
    t.eq(second, nil)
    t.eq(reason, "full")
    settle(first, 400)
    jobs:poll()
    local third = jobs:run("printf three")
    t.ok(third)
    settle(third, 400)
    jobs:poll()
    t.eq(jobs.stats.started, 2)
    t.eq(jobs.stats.completed, 2)
    jobs:dispose()
  end)

  t.it("dispose cancels the timer and the running jobs", function()
    local cancelled = {}
    local app = {
      every = function(_, ms, fn) return { id = "timer", ms = ms, fn = fn } end,
      cancel = function(_, timer) cancelled.timer = timer.id end,
    }
    local jobs = async.new{ app = app }
    jobs:run("sleep 30")
    jobs:dispose()
    t.eq(cancelled.timer, "timer")
    t.eq(#jobs.running, 0)
    t.ok(jobs.disposed)
    jobs:dispose() -- idempotent
  end)

  t.it("the timer polls running jobs", function()
    local timer
    local app = {
      every = function(_, _, fn) timer = fn; return 1 end,
      cancel = function() end,
    }
    local jobs = async.new{ app = app }
    local done
    jobs:run("printf ok", { on_done = function(job) done = job:stdout() end })
    local polls = 0
    while not done and polls < 200 do
      timer()
      polls = polls + 1
      async.sleep(0.01)
    end
    t.eq(done, "ok")
    jobs:dispose()
  end)
end)
