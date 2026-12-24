-- Representative Android benchmark workload module.
--
-- Enabled only when love.filesystem has a `bench.mode` file (written by
-- tests/android_bench.sh through adb run-as).  Keeps the functional fixture
-- untouched while exercising sprites/batches, canvas+shader, streaming audio,
-- Box2D physics, filesystem/save, coroutines/callbacks and pure Lua logic.
-- Every result is a TERMLIB_ANDROID BENCH marker plus bench_result.txt.
local M = {}

M.active = false

local config = {
  seconds = 12,
  warmup = 2,
  autoquit = 0,
  hold = 2,
}

local function parse_config(text)
  for line in tostring(text or ""):gmatch("[^\r\n]+") do
    local key, value = line:match("^%s*([%w_]+)%s*=%s*([%d%.%-]+)%s*$")
    if key and tonumber(value) then
      config[key] = tonumber(value)
    end
  end
  if config.seconds < 0.2 then config.seconds = 0.2 end
  if config.warmup < 0 then config.warmup = 0 end
  if config.hold < 0.1 then config.hold = 0.1 end
end

local function percentile(sorted, p)
  local n = #sorted
  if n == 0 then return 0 end
  local idx = math.ceil(n * p)
  if idx < 1 then idx = 1 elseif idx > n then idx = n end
  return sorted[idx]
end

local function read_cpu_ticks()
  local ok, file = pcall(io.open, "/proc/self/stat", "r")
  if not ok or not file then return 0 end
  local line = file:read("*a") or ""
  file:close()
  local close = line:match(".*()%)")
  if not close then return 0 end
  local fields = {}
  for token in line:sub(close + 1):gmatch("%S+") do
    fields[#fields + 1] = token
  end
  -- After the comm field: [1]=state (field 3), so utime (field 14) is 12
  -- and stime (field 15) is 13.  Android Linux USER_HZ is 100.
  local utime = tonumber(fields[12] or "") or 0
  local stime = tonumber(fields[13] or "") or 0
  return utime + stime
end

local function read_proc_memory()
  local pss, rss = 0, 0
  local ok, file = pcall(io.open, "/proc/self/smaps_rollup", "r")
  if ok and file then
    for line in file:lines() do
      local p = line:match("^Pss:%s+(%d+)%s+kB")
      local r = line:match("^Rss:%s+(%d+)%s+kB")
      if p then pss = tonumber(p) or pss end
      if r then rss = tonumber(r) or rss end
    end
    file:close()
  end
  if rss == 0 then
    local ok2, status = pcall(io.open, "/proc/self/status", "r")
    if ok2 and status then
      for line in status:lines() do
        local r = line:match("^VmRSS:%s+(%d+)%s+kB")
        if r then rss = tonumber(r) or rss end
      end
      status:close()
    end
  end
  return pss, rss
end

local function logic_batch(iterations)
  local x = 1.0001
  local total = 0
  for i = 1, iterations do
    x = x * 1.00001 + (i % 7) * 0.0001
    if x > 100 then x = x - 100 end
    total = total + x
  end
  return total, x
end

local state = nil

local function log(msg)
  print("TERMLIB_ANDROID BENCH " .. msg)
end

function M.start()
  local mode = love.filesystem.read("bench.mode")
  if mode == nil then
    return false
  end
  parse_config(mode)

  local sprite = love.graphics.newImage("assets/sprites.png")
  sprite:setFilter("nearest", "nearest")
  local batch = love.graphics.newSpriteBatch(sprite, 256)
  local sprites = {}
  for i = 1, 192 do
    local x = (i * 37) % 640
    local y = (i * 53) % 480
    sprites[i] = { x = x, y = y, phase = i * 0.17 }
    batch:add(x, y, 0, 1, 1, 8, 8)
  end

  local canvas = love.graphics.newCanvas(640, 480)
  local shader = love.graphics.newShader([[
    extern number time;
    vec4 effect(vec4 color, Image tex, vec2 tc, vec2 sc) {
      vec4 p = Texel(tex, tc);
      p.rgb *= 0.9 + 0.1 * sin(time + sc.y * 0.02);
      return p * color;
    }
  ]])

  local world = love.physics.newWorld(0, 500, false)
  local ground = love.physics.newBody(world, 320, 450, "static")
  local groundShape = love.physics.newEdgeShape(0, 0, 640, 0)
  ground:newFixture(groundShape, 1, 0.4, 0.4)
  local bodies = {}
  for i = 1, 32 do
    local x = 40 + ((i - 1) % 8) * 75
    local y = 40 + math.floor((i - 1) / 8) * 60
    local body = love.physics.newBody(world, x, y, "dynamic")
    local shape = love.physics.newRectangleShape(14, 14)
    body:newFixture(shape, 1, 0.3, 0.4)
    bodies[#bodies + 1] = body
  end

  local music = love.audio.newSource("assets/music.wav", "stream")
  music:setLooping(true)
  music:setVolume(0.25)
  music:play()
  local blip = love.audio.newSource("assets/blip.wav", "static")

  local coroutine_pool = {}
  for i = 1, 12 do
    coroutine_pool[i] = coroutine.create(function(id)
      local acc = id
      for step = 1, 8 do
        acc = acc * 1.03 + step
        if step == 4 and id == 1 then
          love.window.setTitle("TermLib LOVE Bench Coroutine")
          local x, y, w, h = love.window.getSafeArea()
          assert(type(x) == "number" and type(y) == "number" and
                 type(w) == "number" and type(h) == "number")
        end
        coroutine.yield(acc)
      end
      return acc
    end)
  end

  state = {
    sprite = sprite,
    batch = batch,
    sprites = sprites,
    canvas = canvas,
    shader = shader,
    world = world,
    bodies = bodies,
    music = music,
    blip = blip,
    coroutine_pool = coroutine_pool,
    coroutine_next = 1,
    coroutine_done = 0,
    frames_total = 0,
    measured_frames = {},
    measured_elapsed = 0,
    start_time = love.timer.getTime(),
    last_time = nil,
    measure_started = nil,
    last_sample_second = 0,
    gc_start = math.floor(collectgarbage("count")),
    gc_peak = math.floor(collectgarbage("count")),
    cpu_ticks_start = 0,
    rss_start = 0,
    pss_start = 0,
    peak_rss = 0,
    peak_pss = 0,
    logic_iters = 50000,
    logic_total_ms = 0,
    logic_ops_total = 0,
    physics_steps = 0,
    save_writes = 0,
    save_reads = 0,
    save_bytes = 0,
    save_ms = 0,
    coroutine_yields = 0,
    finished = false,
    done_at = nil,
    result_line = nil,
  }
  M.active = true
  log(string.format(
    "START seconds=%.2f warmup=%.2f lua_logic_iters=%d pool=%d sprites=%d bodies=%d",
    config.seconds, config.warmup, state.logic_iters,
    #state.coroutine_pool, #state.sprites, #state.bodies))
  return true
end

local function snapshot_samples()
  local sorted = {}
  for i = 1, #state.measured_frames do sorted[i] = state.measured_frames[i] end
  table.sort(sorted)
  local n = #sorted
  local sum = 0
  for i = 1, n do sum = sum + sorted[i] end
  local avg = n > 0 and (sum / n) or 0
  return {
    frames = n,
    avg_ms = avg,
    median_ms = percentile(sorted, 0.50),
    p95_ms = percentile(sorted, 0.95),
    p99_ms = percentile(sorted, 0.99),
    max_ms = n > 0 and sorted[n] or 0,
  }
end

local function finish()
  state.finished = true
  local now = love.timer.getTime()
  state.done_at = now
  local stats = snapshot_samples()
  local gc_end = math.floor(collectgarbage("count"))
  if gc_end > state.gc_peak then state.gc_peak = gc_end end
  local cpu_ticks_end = read_cpu_ticks()
  local cpu_ms = (cpu_ticks_end - state.cpu_ticks_start) * 10
  local cpu_ms_per_frame = stats.frames > 0 and (cpu_ms / stats.frames) or 0
  local cpu_equiv_fps = cpu_ms_per_frame > 0 and (1000 / cpu_ms_per_frame) or 0
  local pss_kb, rss_kb = read_proc_memory()
  if rss_kb > state.peak_rss then state.peak_rss = rss_kb end
  if pss_kb > state.peak_pss then state.peak_pss = pss_kb end
  local last_music_tell = state.last_music_tell or 0
  local pool_count = state.coroutine_pool and #state.coroutine_pool or 12

  local cleanup_start = love.timer.getTime()
  if state.music then
    state.music:stop()
    state.music = nil
  end
  state.blip = nil
  state.batch = nil
  state.sprite = nil
  state.canvas = nil
  state.shader = nil
  state.world = nil
  state.bodies = nil
  state.sprites = nil
  state.coroutine_pool = nil
  collectgarbage("collect")
  local cleanup_ms = (love.timer.getTime() - cleanup_start) * 1000
  local cleanup_gc = math.floor(collectgarbage("count"))
  local music_tell = last_music_tell
  local logic_ms = state.logic_total_ms
  local logic_ops_s = logic_ms > 0 and (state.logic_ops_total * 1000 / logic_ms) or 0

  local line = string.format(
    "run_ms=%.3f warmup_s=%.2f measure_s=%.3f frames=%d fps=%.2f " ..
    "avg_ms=%.3f median_ms=%.3f p95_ms=%.3f p99_ms=%.3f max_ms=%.3f " ..
    "gc_start_kb=%d gc_peak_kb=%d gc_end_kb=%d cleanup_gc_kb=%d " ..
    "cpu_ms=%.3f cpu_ms_per_frame=%.3f cpu_equiv_fps=%.2f " ..
    "pss_kb=%d rss_kb=%d peak_pss_kb=%d peak_rss_kb=%d " ..
    "lua_logic_ms=%.6f lua_logic_ops_s=%.1f " ..
    "physics_steps=%d physics_bodies=%d save_writes=%d save_reads=%d save_bytes=%d save_ms=%.3f " ..
    "coroutine_pool=%d coroutine_yields=%d coroutine_done=%d " ..
    "music_tell=%.3f cleanup_ms=%.3f",
    now - state.start_time, config.warmup, config.seconds,
    stats.frames, stats.frames / config.seconds,
    stats.avg_ms, stats.median_ms, stats.p95_ms, stats.p99_ms, stats.max_ms,
    state.gc_start, state.gc_peak, gc_end, cleanup_gc,
    cpu_ms, cpu_ms_per_frame, cpu_equiv_fps,
    pss_kb, rss_kb, state.peak_pss, state.peak_rss,
    logic_ms, logic_ops_s,
    state.physics_steps, 32, state.save_writes, state.save_reads, state.save_bytes, state.save_ms,
    pool_count, state.coroutine_yields, state.coroutine_done,
    music_tell, cleanup_ms)
  state.result_line = line
  love.filesystem.write("bench_result.txt", line .. "\n")
  log("DONE " .. line)
end

function M.update(dt)
  if not state or state.finished then
    if state and state.finished and config.autoquit > 0 and state.done_at
       and love.timer.getTime() - state.done_at >= config.hold then
      love.event.quit(0)
    end
    return
  end

  local now = love.timer.getTime()
  local elapsed = now - state.start_time
  local frame_ms = 0
  if state.last_time then
    frame_ms = (now - state.last_time) * 1000
  end
  state.last_time = now
  state.frames_total = state.frames_total + 1

  -- Update sprite batch positions (sprites/batches workload).
  local t = elapsed
  for i = 1, #state.sprites do
    local s = state.sprites[i]
    local x = (s.x + math.sin(t * 1.3 + s.phase) * 12) % 640
    local y = (s.y + math.cos(t * 1.1 + s.phase) * 8) % 480
    state.batch:set(i, x, y, 0, 1, 1)
  end

  -- Physics step (Box2D).
  state.world:step(1 / 60, 8, 3)
  state.physics_steps = state.physics_steps + 1

  -- Streaming audio clock + periodic effect.
  if state.music then
    state.last_music_tell = state.music:tell()
    if state.frames_total % 45 == 0 then
      state.blip:stop()
      state.blip:play()
    end
  end

  -- Coroutines/callbacks: resume a rotating subset of a persistent pool.
  for _ = 1, 2 do
    local i = state.coroutine_next
    state.coroutine_next = (i % #state.coroutine_pool) + 1
    local co = state.coroutine_pool[i]
    if coroutine.status(co) == "dead" then
      state.coroutine_pool[i] = coroutine.create(function(id)
        local acc = id
        for step = 1, 8 do
          acc = acc * 1.03 + step
          if step == 4 and id == 1 then
            love.window.setTitle("TermLib LOVE Bench Coroutine")
            local x, y, w, h = love.window.getSafeArea()
            assert(type(x) == "number" and type(y) == "number" and
                   type(w) == "number" and type(h) == "number")
          end
          coroutine.yield(acc)
        end
        return acc
      end)
      co = state.coroutine_pool[i]
    end
    local ok, value = coroutine.resume(co)
    if ok then
      state.coroutine_yields = state.coroutine_yields + 1
      if coroutine.status(co) == "dead" then
        state.coroutine_done = state.coroutine_done + 1
      end
    end
  end

  -- Filesystem/save workload: write and read back a small record.
  if state.frames_total % 5 == 0 then
    local payload = string.format("bench:%08d:%s", state.frames_total, string.rep("x", 512))
    local save_start = love.timer.getTime()
    local wrote = love.filesystem.write("bench_save.txt", payload)
    local readback = love.filesystem.read("bench_save.txt")
    local save_ms = (love.timer.getTime() - save_start) * 1000
    state.save_ms = state.save_ms + save_ms
    if wrote then state.save_writes = state.save_writes + 1 end
    if readback then
      state.save_reads = state.save_reads + 1
      state.save_bytes = state.save_bytes + #readback
      assert(readback == payload, "bench save readback mismatch")
    end
  end

  -- Independent pure Lua logic throughput (gameplay-style arithmetic/table loop).
  local logic_start = love.timer.getTime()
  local checksum = logic_batch(state.logic_iters)
  local logic_ms = (love.timer.getTime() - logic_start) * 1000
  assert(checksum ~= nil)
  state.logic_total_ms = state.logic_total_ms + logic_ms
  state.logic_ops_total = state.logic_ops_total + state.logic_iters

  -- GC accounting from the public Lua API.
  local gc_kb = math.floor(collectgarbage("count"))
  if gc_kb > state.gc_peak then state.gc_peak = gc_kb end

  -- Warmup vs measured window.
  if elapsed < config.warmup then
    state.measure_started = nil
    return
  end
  if state.measure_started == nil then
    state.measure_started = now
    state.gc_start = gc_kb
    if gc_kb > state.gc_peak then state.gc_peak = gc_kb end
    state.cpu_ticks_start = read_cpu_ticks()
    state.pss_start, state.rss_start = read_proc_memory()
    state.peak_pss = state.pss_start
    state.peak_rss = state.rss_start
    log(string.format("WINDOW start=%.3f rss_kb=%d pss_kb=%d",
      now, state.rss_start, state.pss_start))
  end

  if state.measure_started and elapsed >= config.warmup then
    local measure_elapsed = now - state.measure_started
    if measure_elapsed <= config.seconds then
      if frame_ms > 0 then
        state.measured_frames[#state.measured_frames + 1] = frame_ms
      end
      state.measured_elapsed = measure_elapsed
      local second = math.floor(measure_elapsed)
      if second > state.last_sample_second then
        state.last_sample_second = second
        local sample_pss, sample_rss = read_proc_memory()
        if sample_rss > state.peak_rss then state.peak_rss = sample_rss end
        if sample_pss > state.peak_pss then state.peak_pss = sample_pss end
        local stats = snapshot_samples()
        log(string.format(
          "SAMPLE t=%.0f frames=%d avg_ms=%.3f median_ms=%.3f p95_ms=%.3f p99_ms=%.3f " ..
          "gc_kb=%d rss_kb=%d pss_kb=%d logic_ops_s=%.1f " ..
          "physics_steps=%d save_reads=%d yields=%d music_tell=%.3f",
          second, stats.frames, stats.avg_ms, stats.median_ms, stats.p95_ms, stats.p99_ms,
          gc_kb, sample_rss, sample_pss,
          state.logic_total_ms > 0 and (state.logic_ops_total * 1000 / state.logic_total_ms) or 0,
          state.physics_steps, state.save_reads, state.coroutine_yields,
          state.last_music_tell or 0))
      end
    else
      finish()
      return
    end
  end
end

function M.draw()
  local ww, wh = love.graphics.getDimensions()
  love.graphics.clear(0.02, 0.03, 0.06, 1)
  love.graphics.setColor(1, 1, 1, 1)
  if state.finished then
    love.graphics.print("TermLib LOVE Android benchmark complete", 14, 12)
    if state.result_line then
      love.graphics.printf(state.result_line, 14, 34, ww - 28, "left")
    end
    return
  end
  local scale = math.min(ww / 640, wh / 480)
  local ox = (ww - 640 * scale) * 0.5
  local oy = (wh - 480 * scale) * 0.5
  love.graphics.push()
  love.graphics.translate(ox, oy)
  love.graphics.scale(scale)

  love.graphics.setCanvas(state.canvas)
  love.graphics.clear(0.02, 0.02, 0.05, 1)
  love.graphics.setShader(state.shader)
  state.shader:send("time", love.timer.getTime())
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(state.batch)
  love.graphics.setShader()
  if state.bodies then
    love.graphics.setColor(0.4, 0.8, 0.6, 0.7)
    for i = 1, #state.bodies do
      local x, y = state.bodies[i]:getPosition()
      love.graphics.rectangle("fill", x - 7, y - 7, 14, 14)
    end
  end
  love.graphics.setCanvas()
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(state.canvas)
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.print("TermLib LOVE Android benchmark", 14, 12)
  love.graphics.print(string.format("frames %d  elapsed %.2fs  logic %.0f ops/s",
    state.frames_total, love.timer.getTime() - state.start_time,
    state.logic_total_ms > 0 and (state.logic_ops_total * 1000 / state.logic_total_ms) or 0), 14, 32)
  if state.finished then
    love.graphics.print("benchmark complete; collect logs then stop app", 14, 52)
  end
  love.graphics.pop()
end

return M
