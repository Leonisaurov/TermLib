-- Differential render tests: the regional diff must produce exactly the same
-- terminal content as a full diff for the cells it covers, and must not touch
-- cells outside its regions. Randomized but reproducible (fixed seeds).
local t = require("harness")
local Screen = require("termlib.screen")
local unicode = require("termlib.unicode")

local CLUSTERS = { "a", "Z", " ", "日", "本", "é", "👨‍👩‍👧", "🎮", "─", "→" }
local STYLES = { "", "red", "bold cyan", "underline" }

local seed = 42
local function rand(n)
  seed = (seed * 1103515245 + 12345) % 2147483648
  return seed % n + 1
end

local function clone(screen)
  local copy = Screen.new(screen.w, screen.h)
  for y = 1, screen.h do
    for x = 1, screen.w do
      local c = screen.cells[y][x]
      copy.cells[y][x] = { ch = c.ch, s = c.s, w = c.w, cont = c.cont }
    end
  end
  return copy
end

-- Minimal terminal model: applies the escape sequences our renderer emits.
local function apply_escapes(base, escapes)
  local screen = clone(base)
  local cx, cy = 1, 1
  local i = 1
  local function write_text(text)
    if text ~= "" then
      cx = screen:print(cx, cy, text, "")
    end
  end
  while i <= #escapes do
    local start = escapes:find("\27[", i, true)
    if not start then
      write_text(escapes:sub(i))
      break
    end
    if start > i then write_text(escapes:sub(i, start - 1)) end
    local rest = escapes:sub(start)
    local move = rest:match("^\27%[(%d+);(%d+)H")
    if move then
      local y, x = rest:match("^\27%[(%d+);(%d+)H")
      cy, cx = tonumber(y), tonumber(x)
      i = start + #("\27[" .. y .. ";" .. x .. "H")
    elseif rest:match("^\27%[H") then
      cx, cy = 1, 1
      i = start + 3
    elseif rest:match("^\27%[2J") then
      screen:clear()
      i = start + 4
    else
      local seq = rest:match("^\27%[([%d;?]*[mhl])")
      if seq then
        i = start + 2 + #seq
      else
        i = start + 1
      end
    end
  end
  return screen
end

local function same_cell(a, b)
  return a.ch == b.ch and (a.cont and true or false) == (b.cont and true or false)
end

local function same_screen(expected, actual, region)
  local x1 = region and region.x or 1
  local y1 = region and region.y or 1
  local x2 = region and (region.x + region.w - 1) or expected.w
  local y2 = region and (region.y + region.h - 1) or expected.h
  for y = y1, math.min(y2, expected.h) do
    for x = x1, math.min(x2, expected.w) do
      if not same_cell(expected.cells[y][x], actual.cells[y][x]) then
        return false, string.format("cell %d,%d: expected %q got %q",
          x, y, expected.cells[y][x].ch, actual.cells[y][x].ch)
      end
    end
  end
  return true
end

local function random_screen(w, h)
  local s = Screen.new(w, h)
  for y = 1, h do
    for x = 1, w do
      if rand(3) == 1 then
        s:print(x, y, CLUSTERS[rand(#CLUSTERS)], STYLES[rand(#STYLES)])
      end
    end
  end
  return s
end

local function mutate(target, count)
  for _ = 1, count do
    local x, y = rand(target.w), rand(target.h)
    target:print(x, y, CLUSTERS[rand(#CLUSTERS)], STYLES[rand(#STYLES)])
  end
end

-- One region per row spanning every changed cell of that row.
local function regions_for(base, target)
  local regions = {}
  for y = 1, target.h do
    local min_x, max_x
    for x = 1, target.w do
      if not same_cell(target.cells[y][x], base.cells[y][x]) then
        min_x = min_x and math.min(min_x, x) or x
        max_x = max_x and math.max(max_x, x) or x
      end
    end
    if min_x then
      regions[#regions + 1] = { x = min_x, y = y, w = max_x - min_x + 1, h = 1 }
    end
  end
  return regions
end

t.describe("render differential", function()
  t.it("applies escape sequences into a terminal model", function()
    local base = Screen.new(5, 1)
    local target = Screen.new(5, 1)
    target:print(2, 1, "ab", "red")
    local applied = apply_escapes(base, target:render(base))
    t.ok((same_screen(target, applied)))
  end)

  for case = 1, 40 do
    t.it("regional diff equals full diff (case " .. case .. ")", function()
      local w, h = 12 + rand(20), 4 + rand(6)
      local base = random_screen(w, h)
      local target = clone(base)
      mutate(target, 1 + rand(6))

      -- full diff reference
      local full_applied = apply_escapes(base, target:render(base))
      local ok, message = same_screen(target, full_applied)
      t.ok(ok, message)

      -- regional diff
      local regions = regions_for(base, target)
      if #regions > 0 then
        local regional_applied = apply_escapes(base, target:render(base, regions))
        for _, region in ipairs(regions) do
          local cell_ok, cell_message = same_screen(target, regional_applied, region)
          t.ok(cell_ok, cell_message)
        end
        -- cells outside every region must be untouched
        local covered = Screen.new(w, h)
        for _, region in ipairs(regions) do
          covered:fill(region.x, region.y, region.w, region.h, "#")
        end
        for y = 1, h do
          for x = 1, w do
            if covered.cells[y][x].ch ~= "#" then
              t.ok(same_cell(base.cells[y][x], regional_applied.cells[y][x]),
                string.format("untouched cell %d,%d changed", x, y))
            end
          end
        end
      end
    end)
  end
end)
