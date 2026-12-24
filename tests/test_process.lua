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
    local run_id = tostring({}):match("0x(%x+)") or tostring(os.time())
    local dir = (t.root or ".") .. "/build/tests/process-" .. run_id
    os.execute("rm -rf " .. dir .. " && mkdir -p " .. dir)
    local job = process.spawn("pwd", { cwd = dir })
    local result = job:collect()
    t.contains(result.stdout, "build/tests/process")
  end)

  t.it("finishes with an error when the working directory does not exist", function()
    -- Regression: the `cd` prefix used to fail before the wrapper, so no
    -- status file was ever written and wait() without a timeout hung.
    local job = process.spawn("pwd", { cwd = "build/tests/definitely-missing-dir" })
    local code = job:wait({ timeout_ms = 2000, interval = 0.02 })
    t.ok(code ~= nil, "job finished instead of hanging")
    t.ok(code ~= 0, "job reports failure")
    job:cleanup()
  end)

  t.it("bounds captured output", function()
    local job = process.spawn("yes x | head -c 20000", { max_output_bytes = 1000 })
    local result = job:collect()
    t.eq(result.code, 0)
    t.ok(#result.stdout <= 1020, "stdout is bounded")
    t.contains(result.stdout, "output truncated")
  end)

  t.it("never treats a partial status file as an exit code", function()
    -- Regression for the generations-old intermittent failure: the reader
    -- could observe an empty/partial status file and report -1 for success.
    t.eq(process.parse_status(nil), nil)
    t.eq(process.parse_status(""), nil)
    t.eq(process.parse_status("-"), nil)
    t.eq(process.parse_status("1"), 1)
    t.eq(process.parse_status("0\n"), 0)
    t.eq(process.parse_status(" 127 "), 127)
    t.eq(process.parse_status("-15\n"), -15)
    t.eq(process.parse_status("12x"), nil)
  end)

  t.it("cancels the whole process group", function()
    local run_id = tostring({}):match("0x(%x+)") or tostring(os.time())
    local dir = (t.root or ".") .. "/build/tests/process-group-" .. run_id
    os.execute("rm -rf " .. dir .. " && mkdir -p " .. dir)
    for round = 1, 3 do
      local marker = dir .. "/child-ran-" .. round
      local started = dir .. "/child-started-" .. round
      local job = process.spawn("sh -c 'echo up > " .. started
        .. "; (sleep 2; echo done > " .. marker .. ") & wait'")
      -- Wait until the descendant really exists: cancelling before it is
      -- spawned would pass for the wrong reason.
      local function exists(path)
        local f = io.open(path)
        if f then f:close() return true end
        return false
      end
      local deadline = 0
      while not exists(started) and deadline < 100 do
        process.sleep(0.01)
        deadline = deadline + 1
      end
      t.ok(deadline < 100, "descendant started")
      job:poll() -- records the process identity / group
      job:cancel()
      job:wait({ timeout_ms = 3000, interval = 0.02 })
      process.sleep(2.3)
      local f = io.open(marker)
      if f then f:close() end
      t.eq(f, nil, "background descendant must not survive cancellation (round " .. round .. ")")
      job:cleanup()
    end
  end)

  t.it("manages a larger batch without losing jobs", function()
    local manager = process.manager{ max_jobs = 4 }
    local expected_failed = 0
    for i = 1, 30 do
      while not manager:start("sh -c 'sleep 0.01; exit " .. (i % 3 == 0 and 1 or 0) .. "'") do
        manager:poll()
        process.sleep(0.01)
      end
      if i % 3 == 0 then expected_failed = expected_failed + 1 end
    end
    manager:wait()
    t.eq(manager.stats.started, 30)
    t.eq(manager.stats.failed, expected_failed)
  end)

  t.it("removes the shared temporary directory after the last job", function()
    local job = process.spawn("true")
    local dir = job.dir
    t.ok(dir ~= nil and dir ~= "", "temporary directory recorded")
    job:wait()
    job:cleanup()
    local leftover = io.open(dir .. "/.", "r")
    if leftover then leftover:close() end
    t.eq(leftover, nil, "temporary directory was removed")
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
