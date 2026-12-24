-- Independent bounded fuzz/invariant probe for TermLib's terminal input
-- parser. Loads the materialized product tree from LUA_PATH (set by the
-- workflow), never the Quality Lab's own copy.
--
-- usage: lua5.4 quality/product/input_fuzz.lua [--json=PATH] [--md=PATH]
local opts = {}
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  else error("unknown option " .. a) end
end
opts.json = opts.json or "quality-input-fuzz.json"
opts.md = opts.md or "quality-input-fuzz.md"
local input = require("termlib.input")
local checks = {}
local function check(id, ok, detail)
  checks[#checks + 1] = { id = id, ok = ok and true or false, detail = detail or "" }
  print(string.format("%-4s %-48s %s", ok and "PASS" or "FAIL", id, detail or ""))
  return ok
end
local function validate_events(events)
  if type(events) ~= "table" then return false, "events-not-table" end
  for i, ev in ipairs(events) do
    if type(ev) ~= "table" then return false, "event-not-table:" .. i end
    if ev.type ~= "key" and ev.type ~= "mouse" and ev.type ~= "paste"
       and ev.type ~= "focus" then
      return false, "unknown-event-type:" .. tostring(ev.type)
    end
    if ev.type == "key" and type(ev.key) ~= "string" then return false, "key-missing" end
    if ev.type == "paste" and type(ev.text) ~= "string" then return false, "paste-text-missing" end
    if ev.type == "mouse" and type(ev.button) ~= "string" then return false, "mouse-button-missing" end
  end
  return true, ""
end

local rng = 0x5eed1234
local function rnd()
  rng = (rng * 1103515245 + 12345) & 0x7fffffff
  return rng
end
local function random_bytes(n)
  local t = {}
  for i = 1, n do t[i] = string.char(rnd() % 256) end
  return table.concat(t)
end

-- 1. Random malformed and mixed terminal bytes across random chunk splits.
local start = os.clock()
local error_count, event_count, chunks = 0, 0, 0
for case = 1, 300 do
  local p = input.Parser.new()
  local data = random_bytes(rnd() % 2048)
  local pos = 1
  while pos <= #data do
    local n = 1 + rnd() % 17
    local piece = data:sub(pos, pos + n - 1)
    pos = pos + n
    chunks = chunks + 1
    local ok, events = pcall(function() return p:feed(piece) end)
    if not ok then
      error_count = error_count + 1
    else
      local valid, why = validate_events(events)
      if not valid then error_count = error_count + 1 end
      event_count = event_count + #events
    end
  end
  local ok, events = pcall(function() return p:flush() end)
  if not ok then error_count = error_count + 1
  else
    local valid = validate_events(events)
    if not valid then error_count = error_count + 1 end
    event_count = event_count + #events
  end
  if p:pending() then error_count = error_count + 1 end
end
check("random-bytes.no-error-valid-events", error_count == 0 and event_count > 0,
  string.format("cases=300 chunks=%d events=%d errors=%d elapsed=%.3fs",
    chunks, event_count, error_count, os.clock() - start))

-- 2. Split bracketed paste preserves exact payload and yields one paste event.
local payload = {}
for i = 1, 2000 do payload[i] = string.char(32 + (i * 37 + 11) % 95) end
local paste_text = table.concat(payload)
local full = "\27[200~" .. paste_text .. "\27[201~"
local p = input.Parser.new()
local events = {}
for i = 1, #full do
  local chunk = full:sub(i, i)
  local got = p:feed(chunk)
  for _, ev in ipairs(got) do events[#events + 1] = ev end
end
local gotflush = p:flush()
for _, ev in ipairs(gotflush) do events[#events + 1] = ev end
check("paste.bytewise-exact-one-event",
  #events == 1 and events[1].type == "paste" and events[1].text == paste_text
  and not p:pending(),
  string.format("events=%d len=%d match=%s", #events,
    #(events[1] and events[1].text or ""),
    tostring(events[1] and events[1].text == paste_text)))

-- 3. Large plain chunk and large bracketed paste complete with bounded work.
local plain = string.rep("aB3 !~", 30000) -- 180,000 bytes
local p2 = input.Parser.new()
local t0 = os.clock()
local pe = p2:feed(plain)
local plain_elapsed = os.clock() - t0
check("plain-180KB.complete-no-loss",
  #pe == #plain and pe[1].text == "a" and pe[#pe].text == "~" and not p2:pending()
  and plain_elapsed < 15,
  string.format("bytes=%d events=%d elapsed=%.3fs", #plain, #pe, plain_elapsed))
local big_payload = string.rep("x", 262144)
local bp = "\27[200~" .. big_payload .. "\27[201~"
local p3 = input.Parser.new()
local t1 = os.clock()
local bev = {}
for _, ev in ipairs(p3:feed(bp:sub(1, 131073))) do bev[#bev + 1] = ev end
for _, ev in ipairs(p3:feed(bp:sub(131074))) do bev[#bev + 1] = ev end
local paste_elapsed = os.clock() - t1
local found = nil
for _, ev in ipairs(bev) do if ev.type == "paste" then found = ev.text end end
check("paste-256KB.chunk-split-exact",
  found == big_payload and paste_elapsed < 15 and not p3:pending(),
  string.format("found_len=%d elapsed=%.3fs events=%d", #(found or ""), paste_elapsed, #bev))

-- 4. Split escape and UTF-8 sequences byte by byte.
local p4 = input.Parser.new()
local seq_events = {}
local utf8char = "日"
for i = 1, #utf8char do
  for _, ev in ipairs(p4:feed(utf8char:sub(i, i))) do seq_events[#seq_events + 1] = ev end
end
local arrows = input.Parser.new()
local aev = {}
local upseq = "\27[A"
for i = 1, #upseq do
  for _, ev in ipairs(arrows:feed(upseq:sub(i, i))) do aev[#aev + 1] = ev end
end
check("utf8-and-csi.split-preserved",
  #seq_events == 1 and seq_events[1].text == "日"
  and #aev == 1 and aev[1].key == "up",
  string.format("utf8=%d/%s csi=%d/%s", #seq_events,
    tostring(seq_events[1] and seq_events[1].text), #aev, tostring(aev[1] and aev[1].key)))

-- 5. Huge malformed input is parsed without reading past boundaries.
local p5 = input.Parser.new()
local malformed = string.rep("\255\254\27[999;999;999;2;1u\27[<999999999;999999999;999999999M", 200)
local ok5, ev5 = pcall(function() return p5:feed(malformed) end)
local valid5 = ok5 and validate_events(ev5)
check("malformed-large-numbers.no-error", ok5 and valid5,
  string.format("ok=%s events=%d", tostring(ok5), ok5 and #ev5 or 0))

local pass, fail = 0, 0
for _, c in ipairs(checks) do if c.ok then pass = pass + 1 else fail = fail + 1 end end
if opts.json ~= "quality-input-fuzz.json" then
  local f = assert(io.open(opts.json, "wb"))
  local parts = {}
  for i, c in ipairs(checks) do
    parts[i] = string.format('{"id":"%s","ok":%s,"detail":"%s"}', c.id,
      tostring(c.ok), c.detail:gsub("\\", "\\\\"):gsub('"', '\\"'))
  end
  f:write(string.format('{"summary":{"total":%d,"pass":%d,"fail":%d},"checks":[%s]}\n',
    #checks, pass, fail, table.concat(parts, ",")))
  f:close()
end
print(string.format("\n%d checks, %d pass, %d fail", #checks, pass, fail))
os.exit(fail == 0 and 0 or 1)
