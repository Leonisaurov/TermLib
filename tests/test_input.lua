local t = require("harness")
local input = require("termlib.input")

local function keys(bytes)
  local parser = input.Parser.new()
  local events = parser:feed(bytes)
  for _, ev in ipairs(parser:flush()) do events[#events + 1] = ev end
  return events
end

t.describe("input parser", function()
  t.it("parses printable characters", function()
    local ev = keys("a")[1]
    t.eq(ev.type, "key")
    t.eq(ev.key, "a")
    t.eq(ev.text, "a")
  end)

  t.it("parses uppercase as shift", function()
    local ev = keys("A")[1]
    t.eq(ev.key, "a")
    t.eq(ev.text, "A")
    t.eq(ev.shift, true)
  end)

  t.it("parses UTF-8 text", function()
    local ev = keys("日")[1]
    t.eq(ev.key, "日")
    t.eq(ev.text, "日")
  end)

  t.it("parses control keys", function()
    t.eq(keys("\3")[1].key, "c")
    t.eq(keys("\3")[1].ctrl, true)
    t.eq(keys("\13")[1].key, "enter")
    t.eq(keys("\9")[1].key, "tab")
    t.eq(keys("\127")[1].key, "backspace")
  end)

  t.it("parses arrows", function()
    t.eq(keys("\27[A")[1].key, "up")
    t.eq(keys("\27[B")[1].key, "down")
    t.eq(keys("\27[C")[1].key, "right")
    t.eq(keys("\27[D")[1].key, "left")
    t.eq(keys("\27OA")[1].key, "up")
  end)

  t.it("parses modified arrows", function()
    local ev = keys("\27[1;5C")[1]
    t.eq(ev.key, "right")
    t.eq(ev.ctrl, true)
  end)

  t.it("parses navigation keys", function()
    t.eq(keys("\27[H")[1].key, "home")
    t.eq(keys("\27[F")[1].key, "end")
    t.eq(keys("\27[5~")[1].key, "pageup")
    t.eq(keys("\27[6~")[1].key, "pagedown")
    t.eq(keys("\27[3~")[1].key, "delete")
    t.eq(keys("\27[Z")[1].key, "backtab")
  end)

  t.it("parses function keys", function()
    t.eq(keys("\27OP")[1].key, "f1")
    t.eq(keys("\27[24~")[1].key, "f12")
  end)

  t.it("parses alt+char", function()
    local ev = keys("\27x")[1]
    t.eq(ev.key, "x")
    t.eq(ev.alt, true)
  end)

  t.it("resolves a lone ESC on flush", function()
    local parser = input.Parser.new()
    t.eq(#parser:feed("\27"), 0)
    local ev = parser:flush()[1]
    t.eq(ev.key, "escape")
  end)

  t.it("waits for split escape sequences", function()
    local parser = input.Parser.new()
    t.eq(#parser:feed("\27["), 0)
    local ev = parser:feed("A")[1]
    t.eq(ev.key, "up")
  end)

  t.it("waits for split UTF-8", function()
    local parser = input.Parser.new()
    local bytes = "日"
    t.eq(#parser:feed(bytes:sub(1, 2)), 0)
    local ev = parser:feed(bytes:sub(3))[1]
    t.eq(ev.text, "日")
  end)

  t.it("parses SGR mouse press", function()
    local ev = keys("\27[<0;10;5M")[1]
    t.eq(ev.type, "mouse")
    t.eq(ev.button, "left")
    t.eq(ev.action, "press")
    t.eq(ev.x, 10)
    t.eq(ev.y, 5)
  end)

  t.it("parses mouse release", function()
    local ev = keys("\27[<0;3;4m")[1]
    t.eq(ev.action, "release")
    t.eq(ev.button, "left")
  end)

  t.it("parses wheel", function()
    local ev = keys("\27[<64;1;1M")[1]
    t.eq(ev.button, "wheel_up")
    t.eq(keys("\27[<65;1;1M")[1].button, "wheel_down")
  end)

  t.it("parses bracketed paste", function()
    local events = keys("\27[200~hello 世界\27[201~")
    t.eq(#events, 1)
    t.eq(events[1].type, "paste")
    t.eq(events[1].text, "hello 世界")
  end)

  t.it("parses a large plain chunk in one feed without loss", function()
    local parser = input.Parser.new()
    local chunk = string.rep("abc XYZ 123 ", 400)
    local events = parser:feed(chunk)
    t.eq(#events, #chunk)
    t.eq(events[1].text, "a")
    t.eq(events[#events].text, " ")
    t.eq(parser:pending(), false)
  end)

  t.it("keeps a split bracketed paste marker intact", function()
    local parser = input.Parser.new()
    t.eq(#parser:feed("\27[200~abc\27[201"), 0)
    local events = parser:feed("~ tail")
    t.eq(events[1].type, "paste")
    t.eq(events[1].text, "abc")
    t.eq(events[2].text, " ")
    local rest = {}
    for i = 3, #events do rest[#rest + 1] = events[i].text end
    t.eq(table.concat(rest), "tail")
  end)

  t.it("encodes symbolic key tokens", function()
    t.eq(input.encode("up"), "\27[A")
    t.eq(input.encode("enter"), "\r")
    t.eq(input.encode("ctrl+c"), "\3")
    t.eq(input.encode("alt+x"), "\27x")
    t.eq(input.encode("text:up"), "up")
    t.eq(input.encode("hola"), "hola")
  end)
end)
