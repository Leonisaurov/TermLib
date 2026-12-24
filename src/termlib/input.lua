-- TermLib: keyboard / mouse / paste escape sequence parser.
-- Feed raw bytes from the terminal with parser:feed(s); it returns a list of
-- events: {type="key"|"mouse"|"paste", ...}. Call parser:flush() after an
-- input timeout to resolve a lone ESC into the Escape key.

local utf8 = require("termlib.utf8")

local M = {}

local Parser = {}
Parser.__index = Parser
M.Parser = Parser

local SS3_KEYS = {
  A = "up", B = "down", C = "right", D = "left",
  H = "home", F = "end", P = "f1", Q = "f2", R = "f3", S = "f4",
}

local TILDE_KEYS = {
  [1] = "home", [2] = "insert", [3] = "delete", [4] = "end",
  [5] = "pageup", [6] = "pagedown", [7] = "home", [8] = "end",
  [11] = "f1", [12] = "f2", [13] = "f3", [14] = "f4", [15] = "f5",
  [17] = "f6", [18] = "f7", [19] = "f8", [20] = "f9", [21] = "f10",
  [23] = "f11", [24] = "f12",
}

local CSI_LETTER_KEYS = {
  A = "up", B = "down", C = "right", D = "left",
  H = "home", F = "end", Z = "backtab", P = "f1", Q = "f2", R = "f3", S = "f4",
}

-- Modifier parameter (xterm): 2=shift, 3=alt, 4=shift+alt, 5=ctrl, ...
local function apply_modifier(ev, mod)
  mod = tonumber(mod) or 1
  if mod < 2 then return ev end
  local bits = mod - 1
  ev.shift = bits % 2 == 1
  ev.alt = math.floor(bits / 2) % 2 == 1
  ev.ctrl = math.floor(bits / 4) % 2 == 1
  return ev
end

function Parser.new()
  return setmetatable({ buf = "", paste = nil }, Parser)
end

local function key(name, extra)
  local ev = { type = "key", key = name }
  if extra then
    for k, v in pairs(extra) do ev[k] = v end
  end
  return ev
end

--- UTF-8 encode one codepoint (the parser only needs it for kitty key codes).
local function utf8_encode(cp)
  if cp < 0x80 then return string.char(cp) end
  if cp < 0x800 then
    return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64)
  end
  if cp < 0x10000 then
    return string.char(0xE0 + math.floor(cp / 4096),
      0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
  end
  if cp < 0x110000 then
    return string.char(0xF0 + math.floor(cp / 262144),
      0x80 + math.floor(cp / 4096) % 64,
      0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
  end
  return nil
end

local KITTY_KEYS = {
  [9] = "tab", [13] = "enter", [27] = "escape", [127] = "backspace", [32] = "space",
}

--- CSI ... u from the kitty keyboard protocol (disambiguate flag):
-- `code[:shifted[:base]] ; modifiers[:event-type] ; text`.
-- Release events are dropped; modifiers use the xterm bit mask.
function Parser:kitty_key(params)
  local code_field, rest = params:match("^([^;]*);?(.*)$")
  local code = tonumber((code_field or ""):match("^(%d+)"))
  if not code then return nil end
  local mods = tonumber((rest or ""):match("^(%d+)")) or 1
  local event_type = tonumber((rest or ""):match("^%d+:(%d+)")) or 1
  if event_type == 3 then return nil end
  local ev
  local name = KITTY_KEYS[code]
  if name then
    ev = key(name, code == 32 and { text = " " } or nil)
  else
    local ch = utf8_encode(code)
    if not ch then return nil end
    ev = self:char_event(ch)
  end
  if not ev then return nil end
  return apply_modifier(ev, mods)
end

function Parser:char_event(ch, mods)
  local cp = utf8.codepoint(ch, 1) or 0
  local ev
  if cp >= 65 and cp <= 90 then
    ev = key(ch:lower(), { text = ch, shift = true })
  elseif cp == 32 then
    ev = key("space", { text = " " })
  else
    ev = key(ch, { text = ch })
  end
  if mods then
    for k, v in pairs(mods) do ev[k] = v end
  end
  return ev
end

function Parser:csi(params, final)
  if final == "I" and params == "" then return { type = "focus", focused = true } end
  if final == "O" and params == "" then return { type = "focus", focused = false } end
  if final == "u" then return self:kitty_key(params) end
  if params:sub(1, 1) == "<" and (final == "M" or final == "m") then
    local b, x, y = params:match("^<(%d+);(%d+);(%d+)$")
    if not b then return nil end
    b, x, y = tonumber(b), tonumber(x), tonumber(y)
    local ev = {
      type = "mouse", x = x, y = y,
      shift = math.floor(b / 4) % 2 == 1,
      alt = math.floor(b / 8) % 2 == 1,
      ctrl = math.floor(b / 16) % 2 == 1,
    }
    local motion = math.floor(b / 32) % 2 == 1
    local wheel = math.floor(b / 64) % 2 == 1
    local bbits = b % 4
    local names = { [0] = "left", [1] = "middle", [2] = "right" }
    if wheel then
      ev.button = bbits == 0 and "wheel_up" or "wheel_down"
      ev.action = "press"
    elseif final == "m" then
      ev.button = names[bbits] or "none"
      ev.action = "release"
    elseif bbits == 3 then
      ev.button = "none"
      ev.action = motion and "move" or "release"
    else
      ev.button = names[bbits] or "none"
      ev.action = motion and "drag" or "press"
    end
    return ev
  end

  local parts = {}
  for p in params:gmatch("[^;]+") do parts[#parts + 1] = p end

  if final == "~" then
    local num = tonumber(parts[1] or "")
    local name = num and TILDE_KEYS[num]
    if not name then return nil end
    return apply_modifier(key(name), parts[2])
  end

  local name = CSI_LETTER_KEYS[final]
  if not name then return nil end
  return apply_modifier(key(name), parts[2])
end

local EMPTY_EVENTS = {}

function Parser:parse(eof)
  if #self.buf == 0 then return EMPTY_EVENTS end
  local events = {}
  local function push(ev) if ev then events[#events + 1] = ev end end
  local buf = self.buf
  local len = #buf
  local pos = 1
  local keep = nil

  -- Parse in place with a byte cursor: the previous implementation sliced the
  -- remaining buffer once per character (buf = buf:sub(2)), which is quadratic
  -- for an unbracketed chunk of typed/pasted text. Only the unconsumed tail is
  -- copied once at the end.
  while pos <= len do
    local b = buf:byte(pos)

    if self.paste then
      local s, e = buf:find("\27[201~", pos, true)
      if s then
        self.paste[#self.paste + 1] = buf:sub(pos, s - 1)
        push({ type = "paste", text = table.concat(self.paste) })
        self.paste = nil
        pos = e + 1
      else
        local remaining = buf:sub(pos)
        if #remaining > 5 then
          self.paste[#self.paste + 1] = remaining:sub(1, #remaining - 5)
          keep = remaining:sub(#remaining - 4)
        else
          keep = remaining
        end
        break
      end
    elseif b == 27 then
      if len - pos + 1 == 1 then
        if eof then
          push(key("escape"))
          pos = pos + 1
        else
          keep = buf:sub(pos)
          break
        end
      else
        local b2 = buf:byte(pos + 1)
        if b2 == 91 then -- ESC [
          local final_pos
          for i = pos + 2, len do
            local c = buf:byte(i)
            if c >= 0x40 and c <= 0x7E then
              final_pos = i
              break
            end
          end
          if not final_pos then
            keep = eof and "" or buf:sub(pos)
            break
          end
          local params = buf:sub(pos + 2, final_pos - 1)
          local final = buf:sub(final_pos, final_pos)
          pos = final_pos + 1
          if final == "~" and params == "200" then
            self.paste = {}
          elseif final == "~" and params == "201" then
            -- stray end of paste: ignore
          else
            push(self:csi(params, final))
          end
        elseif b2 == 79 then -- ESC O
          if len - pos + 1 < 3 then
            keep = eof and "" or buf:sub(pos)
            break
          end
          local c = buf:sub(pos + 2, pos + 2)
          pos = pos + 3
          push(key(SS3_KEYS[c] or ("ss3_" .. c)))
        else
          local cp, next_i = utf8.decode(buf, pos + 1)
          if not cp then
            keep = eof and "" or buf:sub(pos)
            break
          end
          local ch = buf:sub(pos + 1, next_i - 1)
          pos = next_i
          push(self:char_event(ch, { alt = true }))
        end
      end
    elseif b == 13 or b == 10 then
      pos = pos + 1
      push(key("enter"))
    elseif b == 9 then
      pos = pos + 1
      push(key("tab"))
    elseif b == 127 or b == 8 then
      pos = pos + 1
      push(key("backspace"))
    elseif b < 32 then
      pos = pos + 1
      if b == 0 then
        push(key("space", { ctrl = true }))
      else
        push(key(string.char(b + 96), { ctrl = true }))
      end
    else
      local cp, next_i
      if b < 128 then
        cp, next_i = b, pos + 1 -- printable ASCII: skip utf8.decode
      else
        cp, next_i = utf8.decode(buf, pos)
      end
      if not cp then
        if not eof and (len - pos + 1) < 4 then
          keep = buf:sub(pos)
          break -- maybe incomplete multibyte
        end
        pos = pos + 1
        push(key("?", { text = "?" }))
      else
        local ch = buf:sub(pos, next_i - 1)
        pos = next_i
        if b >= 65 and b <= 90 then
          push({ type = "key", key = string.char(b + 32), text = ch, shift = true })
        elseif b == 32 then
          push({ type = "key", key = "space", text = " " })
        else
          push({ type = "key", key = ch, text = ch })
        end
      end
    end
  end

  if keep ~= nil then
    self.buf = keep
  elseif pos <= len then
    self.buf = buf:sub(pos)
  else
    self.buf = ""
  end
  if #events == 0 then return EMPTY_EVENTS end
  return events
end
function Parser:feed(s)
  if s == nil or s == "" then return EMPTY_EVENTS end
  if #self.buf == 0 then
    self.buf = s
  else
    self.buf = self.buf .. s
  end
  return self:parse(false)
end

function Parser:flush()
  return self:parse(true)
end

--- True while an incomplete sequence is buffered.
function Parser:pending()
  return #self.buf > 0
end

-- Named key tokens used by the dumb/headless terminal backends and tests.
local NAMED_KEYS = {
  enter = "\r", tab = "\t", backtab = "\27[Z", escape = "\27", esc = "\27",
  space = " ", backspace = "\127", insert = "\27[2~", delete = "\27[3~",
  home = "\27[H", ["end"] = "\27[F", pageup = "\27[5~", pagedown = "\27[6~",
  up = "\27[A", down = "\27[B", right = "\27[C", left = "\27[D",
  f1 = "\27OP", f2 = "\27OQ", f3 = "\27OR", f4 = "\27OS",
  f5 = "\27[15~", f6 = "\27[17~", f7 = "\27[18~", f8 = "\27[19~",
  f9 = "\27[20~", f10 = "\27[21~", f11 = "\27[23~", f12 = "\27[24~",
}

--- Encode a symbolic key token ("up", "ctrl+c", "alt+x", "text:up" or any
-- literal text) into the bytes a terminal would send.
function M.encode(token)
  local literal = token:match("^text:(.*)$")
  if literal then return literal end
  if token == "ctrl+space" then return "\0" end
  local ctrl = token:match("^ctrl%+(.+)$")
  if ctrl and #ctrl == 1 then
    return string.char(ctrl:lower():byte() - 96)
  end
  local alt = token:match("^alt%+(.+)$")
  if alt then return "\27" .. alt end
  return NAMED_KEYS[token:lower()] or token
end

M.named_keys = NAMED_KEYS

return M
