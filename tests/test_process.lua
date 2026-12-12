-- Tests for the shared process/job engine.
local t = require("harness")
local process = require("shared.process")

t.describe("process engine", function()
  t.it("runs a command and recovers its exit code", function()
    local job = process.spawn("exit 7")
    local code = job:wait()
    t.eq(code, 7)
    job:cleanup()
  end)

  t.it("captures stdout and stderr", function()
    local job = process.spawn("echo out; echo err >&2")
    local result = job:collect()
    t.eq(result.code, 0)
    t.contains(result.stdout, "out")
    t.contains(result.stderr, "err")
  end)

  t.it("works with exit inside the command (status wrapper)", function()
    local job = process.spawn("sh -c 'exit 3'")
    t.eq(job:wait(), 3)
    job:cleanup()
  end)

  t.it("polls without blocking", function()
    local job = process.spawn("sleep 0.15")
    local first = select(1, job:poll())
    t.eq(first, "running")
    local code = job:wait()
    t.eq(code, 0)
    job:cleanup()
  end)

  t.it("honors timeouts", function()
    local job = process.spawn("sleep 5")
    local code, err = job:wait({ timeout_ms = 300, interval = 0.02 })
    t.eq(code, nil)
    t.eq(err, "timeout")
    job:cleanup()
  end)

  t.it("reports cancellation without pretending the OS said so", function()
    local job = process.spawn("sleep 5")
    job:cancel()
    local code = job:wait({ timeout_ms = 2000, interval = 0.02 })
    t.ok(code ~= 0)
    t.eq(job.cancelled, true)
    job:cleanup()
  end)

  t.it("runs a command in a working directory", function()
    local dir = (t.root or ".") .. "/build/tests/process"
    os.execute("rm -rf " .. dir .. " && mkdir -p " .. dir)
    local job = process.spawn("pwd", { cwd = dir })
    local result = job:collect()
    t.contains(result.stdout, "build/tests/process")
  end)

  t.it("manages several concurrent jobs", function()
    local manager = process.manager{ max_jobs = 3 }
    local started = 0
    for i = 1, 6 do
      local job = manager:start("sh -c 'sleep 0.05; exit " .. (i % 2) .. "'")
      if job then started = started + 1 end
      if manager:slots() == 0 then manager:wait() end
    end
    manager:wait()
    t.eq(started, 6)
    t.eq(manager.stats.started, 6)
    t.eq(manager.stats.failed, 3) -- odd i
  end)
end)
