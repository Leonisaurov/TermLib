-- Coroutine-heavy load: pipelines of wrapped coroutines, nested resumes
-- and many context switches.
local function source(n)
  return coroutine.wrap(function()
    for i = 1, n do coroutine.yield(i) end
  end)
end

local function filter(gen, f)
  return coroutine.wrap(function()
    for v in gen do coroutine.yield(f(v)) end
  end)
end

local function sink(gen)
  local acc = 0
  for v in gen do acc = acc + v end
  return acc
end

-- nested chain: each level resumes the next one
local function chain(depth)
  if depth == 0 then
    return coroutine.wrap(function()
      for i = 1, 50 do coroutine.yield(i) end
    end)
  end
  local inner = chain(depth - 1)
  return coroutine.wrap(function()
    for v in inner do coroutine.yield(v + depth) end
  end)
end

local total = 0
for round = 1, 20 do
  local gen = source(500)
  gen = filter(gen, function(x) return x * 2 end)
  gen = filter(gen, function(x) return x + 1 end)
  total = total + sink(gen)
  for v in chain(10) do total = total + (v % 7) end
end
print(total)
