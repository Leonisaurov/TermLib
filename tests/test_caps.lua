-- Terminal capability detection, protocol policy and focus/kitty input.
local t = require("harness")
local caps = require("termlib.caps")
local ansi = require("termlib.ansi")
local Parser = require("termlib.input").Parser

t.describe("caps / detection", function()
  t.it("is conservative with an unknown terminal", function()
    local c = caps.detect({})
    t.eq(c.colors, "16")
    t.not_ok(c.truecolor)
    t.not_ok(c.kitty_keyboard)
    t.not_ok(c.focus_events)
    t.not_ok(c.osc8)
    t.eq(c.osc52, "deny")
    t.ok(c.bracketed_paste)
  end)

  t.it("dumb terminals get no protocols", function()
    local c = caps.detect({ TERM = "dumb" })
    t.ok(c.plain)
    t.not_ok(c.bracketed_paste)
    t.not_ok(c.sgr_mouse)
    t.eq(c.colors, "plain")
  end)

  t.it("detects a capable terminal by program and color environment", function()
    local c = caps.detect({ TERM = "xterm-kitty", TERM_PROGRAM = "WezTerm",
      COLORTERM = "truecolor", KITTY_WINDOW_ID = "1" })
    t.eq(c.colors, "truecolor")
    t.ok(c.truecolor)
    t.ok(c.kitty_keyboard)
    t.ok(c.focus_events)
    t.ok(c.osc8)
  end)

  t.it("a multiplexer disables the protocols it may not forward", function()
    local c = caps.detect({ TERM = "tmux-256color", TERM_PROGRAM = "WezTerm",
      TMUX = "/tmp/tmux-1000/default,1,0", COLORTERM = "truecolor" })
    t.ok(c.multiplexer)
    t.not_ok(c.kitty_keyboard)
    t.not_ok(c.focus_events)
    t.ok(c.truecolor)
  end)

  t.it("OSC 52 is deny by default and opt-in by policy", function()
    t.eq(caps.detect({ TERM = "xterm-256color" }).osc52, "deny")
    t.eq(caps.detect({ TERM = "xterm-256color", TERMLIB_OSC52 = "allow" }).osc52, "allow")
  end)

  t.it("explicit overrides win over detection", function()
    local c = caps.detect({ TERM = "xterm" }, { osc8 = true, kitty_keyboard = true, colors = "256" })
    t.ok(c.osc8)
    t.ok(c.kitty_keyboard)
    t.eq(c.colors, "256")
  end)

  t.it("summarizes capabilities for diagnostics", function()
    local line = caps.summary(caps.detect({ TERM = "xterm-kitty", KITTY_WINDOW_ID = "1" }))
    t.ok(line:find("kitty_keyboard", 1, true) ~= nil, line)
    t.ok(line:find("osc52=deny", 1, true) ~= nil, line)
  end)
end)

t.describe("caps / escape sequences", function()
  t.it("kitty keyboard pushes and pops the flag", function()
    t.eq(ansi.kitty_keyboard(true), "\27[>1u")
    t.eq(ansi.kitty_keyboard(false), "\27[<u")
  end)

  t.it("focus reporting toggles mode 1004", function()
    t.eq(ansi.focus_events(true), "\27[?1004h")
    t.eq(ansi.focus_events(false), "\27[?1004l")
  end)

  t.it("OSC 8 wraps text in a hyperlink", function()
    local s = ansi.osc8("https://example.com", "link", "id1")
    t.eq(s, "\27]8;id1;https://example.com\27\\link\27]8;;\27\\")
  end)

  t.it("base64 matches RFC 4648 vectors", function()
    t.eq(ansi.base64(""), "")
    t.eq(ansi.base64("f"), "Zg==")
    t.eq(ansi.base64("fo"), "Zm8=")
    t.eq(ansi.base64("foo"), "Zm9v")
    t.eq(ansi.base64("foobar"), "Zm9vYmFy")
  end)

  t.it("OSC 52 encodes the clipboard payload", function()
    t.eq(ansi.osc52("hello"), "\27]52;c;aGVsbG8=\7")
  end)
end)

t.describe("caps / input", function()
  local function events(sequence)
    return Parser.new():feed(sequence)
  end

  t.it("parses focus in and out", function()
    local list = events("\27[I\27[O")
    t.eq(#list, 2)
    t.eq(list[1].type, "focus")
    t.ok(list[1].focused)
    t.not_ok(list[2].focused)
  end)

  t.it("parses kitty CSI u keys with modifiers", function()
    local ctrl_c = events("\27[99;5u")[1]
    t.eq(ctrl_c.key, "c")
    t.ok(ctrl_c.ctrl)
    local enter = events("\27[13u")[1]
    t.eq(enter.key, "enter")
    local accented = events("\27[233u")[1]
    t.eq(accented.text, "\195\169")
  end)

  t.it("drops kitty release events", function()
    local list = events("\27[99;5:3u")
    t.eq(#list, 0)
  end)
end)

t.describe("caps / app policy", function()
  local App = require("termlib.app")

  local function stub_app(osc52)
    local written = {}
    local terminal = {
      plain = false,
      write = function(_, s) written[#written + 1] = s end,
      flush = function() end,
    }
    local app = App.new{ terminal = terminal, caps = { osc52 = osc52 } }
    return app, written
  end

  t.it("copy is refused unless the policy allows it", function()
    local app, written = stub_app("deny")
    t.not_ok(app:copy("secret"))
    t.eq(#written, 0)
  end)

  t.it("copy writes OSC 52 when allowed", function()
    local app, written = stub_app("allow")
    t.ok(app:copy("hello"))
    t.eq(table.concat(written), ansi.osc52("hello"))
  end)
end)
