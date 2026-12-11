-- TermLib: Markdown viewer.
-- Supports headings, paragraphs, bullet/numbered lists, block quotes, fenced
-- code, horizontal rules and inline **bold**, *italic*, `code`, ~~strike~~ and
-- [links](url) (rendered as underlined text). Scrolls with the usual keys.

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")
local style = require("termlib.style")

local Markdown = Widget.extend()
Markdown.__name = "Markdown"

local function inline_segments(text)
  local segments = {}
  local buffer = {}
  local function flush(attr)
    if #buffer > 0 then
      segments[#segments + 1] = { text = table.concat(buffer), attr = attr }
      buffer = {}
    end
  end
  local i = 1
  while i <= #text do
    local rest = text:sub(i)
    local bold, after_bold = rest:match("^%*%*(.-)%*%*()")
    local code, after_code = rest:match("^`(.-)`()")
    local strike, after_strike = rest:match("^~~(.-)~~()")
    local link, _, after_link = rest:match("^%[(.-)%]%((.-)%)()")
    local italic, after_italic = rest:match("^%*(.-)%*()")
    if bold and #bold > 0 then
      flush()
      segments[#segments + 1] = { text = bold, attr = "bold" }
      i = i + after_bold - 1
    elseif code and #code > 0 then
      flush()
      segments[#segments + 1] = { text = code, attr = "code" }
      i = i + after_code - 1
    elseif strike and #strike > 0 then
      flush()
      segments[#segments + 1] = { text = strike, attr = "strikethrough" }
      i = i + after_strike - 1
    elseif link then
      flush()
      segments[#segments + 1] = { text = link, attr = "underline" }
      i = i + after_link - 1
    elseif italic and #italic > 0 then
      flush()
      segments[#segments + 1] = { text = italic, attr = "italic" }
      i = i + after_italic - 1
    else
      local _, _, stop = unicode.clusters(rest)()
      local ch = rest:sub(1, stop or 1)
      buffer[#buffer + 1] = ch
      i = i + #ch
    end
  end
  flush()
  return segments
end
Markdown.inline_segments = inline_segments

local function flatten(segments)
  local plain, spans = {}, {}
  local pos = 1
  for _, seg in ipairs(segments) do
    local start = pos
    plain[#plain + 1] = seg.text
    pos = pos + #seg.text
    if seg.attr then
      spans[#spans + 1] = { start = start, stop = pos - 1, attr = seg.attr }
    end
  end
  return table.concat(plain), spans
end

local function wrap_plain(text, width)
  local ranges = {}
  local pos = 1
  width = math.max(1, width)
  while pos <= #text do
    local rest = text:sub(pos)
    local chunk = unicode.slice(rest, 0, width)
    if chunk == "" then break end
    local cut = #chunk
    if cut < #rest then
      local space = chunk:match(".*()%s")
      if space and space > math.max(1, math.floor(width / 2)) then
        cut = space - 1
      end
    end
    ranges[#ranges + 1] = { start = pos, stop = pos + cut - 1 }
    pos = pos + cut
    while pos <= #text and text:sub(pos, pos):match("%s") do pos = pos + 1 end
  end
  if #ranges == 0 then ranges[1] = { start = 1, stop = 0 } end
  return ranges
end

function Markdown:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.text = opts.text or ""
  self.scroll = 1
  self.focusable = true
  self._lines = nil
  self._lines_width = nil
end

function Markdown:set_text(text)
  self.text = text or ""
  self._lines = nil
  self.scroll = 1
  self:invalidate()
end

function Markdown:_blocks()
  local blocks = {}
  local in_code = false
  local code_lines = {}
  for line in (self.text .. "\n"):gmatch("(.-)\n") do
    if line:match("^%s*```") then
      if in_code then
        blocks[#blocks + 1] = { kind = "code", text = table.concat(code_lines, "\n") }
        code_lines = {}
        in_code = false
      else
        in_code = true
      end
    elseif in_code then
      code_lines[#code_lines + 1] = line
    elseif line:match("^%s*$") then
      blocks[#blocks + 1] = { kind = "blank" }
    elseif line:match("^%s*#+%s") then
      local hashes, title = line:match("^%s*(#+)%s*(.*)$")
      blocks[#blocks + 1] = { kind = "heading", level = #hashes, text = title }
    elseif line:match("^%s*[-*+]%s") then
      blocks[#blocks + 1] = { kind = "bullet", text = line:match("^%s*[-*+]%s+(.*)$") }
    elseif line:match("^%s*%d+[.)]%s") then
      local marker, text = line:match("^%s*(%d+[.)])%s+(.*)$")
      blocks[#blocks + 1] = { kind = "number", marker = marker, text = text }
    elseif line:match("^%s*>%s?") then
      blocks[#blocks + 1] = { kind = "quote", text = line:match("^%s*>%s?(.*)$") }
    elseif line:match("^%s*%-%-%-+%s*$") then
      blocks[#blocks + 1] = { kind = "hr" }
    else
      blocks[#blocks + 1] = { kind = "paragraph", text = line }
    end
  end
  if in_code and #code_lines > 0 then
    blocks[#blocks + 1] = { kind = "code", text = table.concat(code_lines, "\n") }
  end
  return blocks
end

local function split_spans(line_text, spans, range, role)
  local segments = {}
  local cursor = range.start
  for _, span in ipairs(spans) do
    local s = math.max(span.start, range.start)
    local e = math.min(span.stop, range.stop)
    if s > cursor and s <= range.stop then
      segments[#segments + 1] = { text = line_text:sub(cursor, s - 1), role = role }
    end
    if s <= e then
      segments[#segments + 1] = { text = line_text:sub(s, e), role = role, attr = span.attr }
      cursor = e + 1
    end
  end
  if cursor <= range.stop then
    segments[#segments + 1] = { text = line_text:sub(cursor, range.stop), role = role }
  end
  return segments
end

function Markdown:_build_lines(width)
  local lines = {}
  local function push_plain(role, text, prefix)
    prefix = prefix or ""
    local full = prefix .. text
    local plain, spans = flatten(inline_segments(text))
    plain = prefix .. plain
    for _, range in ipairs(wrap_plain(plain, width)) do
      lines[#lines + 1] = { role = role, segments = split_spans(plain, spans, range, role) }
    end
  end

  for _, block in ipairs(self:_blocks()) do
    if block.kind == "heading" then
      local role = block.level == 1 and "markdown_heading1"
        or block.level == 2 and "markdown_heading2" or "markdown_heading3"
      push_plain(role, block.text)
    elseif block.kind == "bullet" then
      push_plain("markdown_bullet", block.text, "• ")
    elseif block.kind == "number" then
      push_plain("markdown_bullet", block.text, block.marker .. " ")
    elseif block.kind == "quote" then
      push_plain("markdown_quote", block.text, "│ ")
    elseif block.kind == "code" then
      for code_line in (block.text .. "\n"):gmatch("(.-)\n") do
        local plain = "  " .. code_line
        for _, range in ipairs(wrap_plain(plain, width)) do
          lines[#lines + 1] = {
            role = "markdown_code",
            segments = { { text = plain:sub(range.start, range.stop), role = "markdown_code" } },
          }
        end
      end
    elseif block.kind == "hr" then
      lines[#lines + 1] = {
        role = "markdown_hr",
        segments = { { text = string.rep("─", math.max(1, math.min(width, 40))), role = "markdown_hr" } },
      }
    elseif block.kind == "blank" then
      lines[#lines + 1] = { role = "markdown_text", segments = {} }
    else
      push_plain("markdown_text", block.text)
    end
  end
  return lines
end

function Markdown:lines(width)
  width = math.max(1, width)
  if self._lines and self._lines_width == width then return self._lines end
  self._lines = self:_build_lines(width)
  self._lines_width = width
  return self._lines
end

function Markdown:preferred_size(max_w, max_h)
  local lines = self:lines(max_w or 40)
  local w = 0
  for _, line in ipairs(lines) do
    local width = 0
    for _, seg in ipairs(line.segments) do width = width + unicode.strwidth(seg.text) end
    w = math.max(w, width)
  end
  return math.min(w, max_w or math.huge), math.min(#lines, max_h or math.huge)
end

function Markdown:_max_scroll()
  return math.max(1, #self:lines(self.w) - self.h + 1)
end

function Markdown:on_key(event)
  if event.key == "up" then self.scroll = self.scroll - 1
  elseif event.key == "down" then self.scroll = self.scroll + 1
  elseif event.key == "pageup" then self.scroll = self.scroll - self.h
  elseif event.key == "pagedown" then self.scroll = self.scroll + self.h
  elseif event.key == "home" then self.scroll = 1
  elseif event.key == "end" then self.scroll = self:_max_scroll()
  else return false end
  self.scroll = math.max(1, math.min(self.scroll, self:_max_scroll()))
  self:invalidate()
  return true
end

function Markdown:on_mouse(event)
  if event.button == "wheel_up" then
    self.scroll = math.max(1, self.scroll - 3)
    self:invalidate()
    return true
  elseif event.button == "wheel_down" then
    self.scroll = math.min(self:_max_scroll(), self.scroll + 3)
    self:invalidate()
    return true
  end
  return false
end

local function inline_style(attr)
  local map = {
    bold = "bold",
    italic = "italic",
    underline = "underline",
    strikethrough = "strikethrough",
    code = "yellow",
  }
  return map[attr] or attr
end

function Markdown:draw(screen)
  if self.w <= 0 or self.h <= 0 then return end
  local lines = self:lines(self.w)
  self.scroll = math.max(1, math.min(self.scroll, self:_max_scroll()))
  screen:push_clip(self.x, self.y, self.w, self.h)
  for i = 0, self.h - 1 do
    local line = lines[self.scroll + i]
    if not line then break end
    local x = self.x
    for _, seg in ipairs(line.segments) do
      local st = self:style_of(seg.role)
      if seg.attr then st = style.new(st):merge(inline_style(seg.attr)) end
      x = screen:print(x, self.y + i, seg.text, st)
      if x > self.x + self.w - 1 then break end
    end
  end
  screen:pop_clip()
end

return Markdown
