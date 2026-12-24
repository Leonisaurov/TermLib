local keep = {}
for i = 1, 20000 do
  local t = { i, tostring(i), { i * 2 } }
  if i % 1000 == 0 then keep[#keep + 1] = t end
end
collectgarbage("collect")
local sum = 0
for _, t in ipairs(keep) do sum = sum + t[1] + t[3][1] end
print(#keep, sum)
local s = {}
for i = 1, 1000 do s[i] = "x" .. i end
collectgarbage()
print(#table.concat(s, "") > 0)
local fns = {}
for i = 1, 100 do fns[i] = function() return i end end
collectgarbage()
print(fns[1](), fns[50](), fns[100]())
local node = { value = 1 }
node.self = node
node.child = { parent = node }
node = nil
collectgarbage()
print("cycle ok")
local held = {}
for i = 1, 100 do held[i] = { payload = string.rep("z", 100) } end
collectgarbage("collect")
print(#held, #held[100].payload)

-- stopped collector: step is inert in generational mode (the 5.4 default),
-- an incremental step still advances, an explicit collect still runs, and a
-- reentrant call from a finalizer validates its option then returns one nil
collectgarbage("stop")
print("stopped step", collectgarbage("step", 20000), collectgarbage("step"), collectgarbage("isrunning"))
local reent = {}
setmetatable({}, {__gc = function()
  reent[1] = tostring(collectgarbage("step", 1))
  local ok, err = pcall(collectgarbage, "step", "bad")
  reent[2] = tostring(ok) .. ":" .. tostring(err):gsub("^.-: ", "")
end})
collectgarbage()
collectgarbage("restart")
print("reentrant", reent[1], reent[2], collectgarbage("isrunning"))
collectgarbage("incremental")
collectgarbage("stop")
print("incremental stopped", collectgarbage("step", 20000), collectgarbage("isrunning"))
collectgarbage("restart")
collectgarbage("generational")
