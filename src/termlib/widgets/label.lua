-- TermLib: Label widget. Supports alignment, vertical alignment and wrapping.

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")

local Label = Widget.extend()
Label.__name = "Label"

function Label:init(opts)
  if type(opts) == "string" then opts = { text = opts } end
  opts = opts or {}
  self.super.init(self, opts)
  self.text = opts.text or ""
  self.text_align = opts.text_align or opts.align or "left"
  self.valign = opts.valign or "top"
  self.wrap = opts.wrap or false
  self.style_explicit = opts.style
end

--- Update the text (string or any value via tostring) and repaint.
function Label:set_text(text)
  self.text = tostring(text or "")
  self:invalidate()
  return self
end

-- Split into logical lines, wrapping to max_w when enabled.
function Label:lines(max_w)
  local out = {}
  for line in (self.text .. "\n"):gmatch("(.-)\n") do
    if self.wrap and max_w and max_w > 0 then
      local words = {}
      for word in (line .. " "):gmatch("(%S+)%s+") do words[#words + 1] = word end
      if #words == 0 then
        out[#out + 1] = ""
      else
        local current = ""
        for _, word in ipairs(words) do
          while unicode.strwidth(word) > max_w do
            if current ~= "" then out[#out + 1] = current; current = "" end
            local head = unicode.truncate(word, max_w)
            if head == "" then break end
            out[#out + 1] = head
            word = word:sub(#head + 1)
          end
          if current == "" then
            current = word
          elseif unicode.strwidth(current) + 1 + unicode.strwidth(word) <= max_w then
            current = current .. " " .. word
          else
            out[#out + 1] = current
            current = word
          end
        end
        if current ~= "" then out[#out + 1] = current end
      end
    else
      out[#out + 1] = line
    end
  end
  return out
end

function Label:preferred_size(max_w, max_h)
  local lines = self:lines(max_w)
  local w = 0
  for _, line in ipairs(lines) do w = math.max(w, unicode.strwidth(line)) end
  return math.min(w, max_w or math.huge), math.min(#lines, max_h or math.huge)
end

function Label:draw(screen)
  if self.w == 0 or self.h == 0 then return end
  local st = self:style_of("label", self.style_explicit)
  local lines = self:lines(self.w)
  local start_y = self.y
  if self.valign == "middle" then
    start_y = self.y + math.max(0, math.floor((self.h - #lines) / 2))
  elseif self.valign == "bottom" then
    start_y = self.y + math.max(0, self.h - #lines)
  end
  for i = 1, math.min(#lines, self.h) do
    local text = lines[i]
    local w = math.min(unicode.strwidth(text), self.w)
    local x = self.x
    if self.text_align == "center" then
      x = self.x + math.max(0, math.floor((self.w - w) / 2))
    elseif self.text_align == "right" then
      x = self.x + math.max(0, self.w - w)
    end
    screen:print(x, start_y + i - 1, text, st)
  end
end

return Label
