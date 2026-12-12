-- Official UAX #29 conformance test (GraphemeBreakTest.txt).
-- The data files are pinned in data/ucd/<version>/ (Unicode 15.1.0).
-- Cases containing lone surrogates are skipped: TermLib strings are valid
-- UTF-8, and surrogate code points cannot be represented as UTF-8.

local t = require("harness")
local unicode = require("termlib.unicode")
local utf8 = require("termlib.utf8")

local ROOT = t.root or "."

local function parse_cases(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local cases = {}
  for line in f:lines() do
    local body = line:gsub("#.*$", "")
    if body:match("%x") then
      -- Lua patterns are byte-based: map the multi-byte boundary symbols to
      -- ASCII markers before parsing.
      local ascii = body:gsub("÷", "D"):gsub("×", "X")
      local boundaries = {}
      local codepoints = {}
      for symbol, hex in ascii:gmatch("([DX])%s*(%x+)") do
        boundaries[#boundaries + 1] = symbol
        codepoints[#codepoints + 1] = tonumber(hex, 16)
      end
      local trailing = ascii:match("([DX])%s*$")
      if #codepoints > 0 then
        boundaries[#boundaries + 1] = trailing or "D"
        cases[#cases + 1] = { boundaries = boundaries, codepoints = codepoints }
      end
    end
  end
  f:close()
  return cases
end

t.describe("Unicode conformance", function()
  t.it("declares the pinned Unicode version", function()
    t.eq(unicode.version, "15.1.0")
  end)

  t.it("passes the official GraphemeBreakTest", function()
    local path = ROOT .. "/data/ucd/15.1.0/GraphemeBreakTest.txt"
    local cases = parse_cases(path)
    t.ok(cases, "test data available: " .. path)
    local total, skipped, failed = 0, 0, 0
    local first_failure
    for index, case in ipairs(cases) do
      local has_surrogate = false
      for _, cp in ipairs(case.codepoints) do
        if cp >= 0xD800 and cp <= 0xDFFF then has_surrogate = true end
      end
      if has_surrogate then
        skipped = skipped + 1
      else
        total = total + 1
        local bytes = {}
        for _, cp in ipairs(case.codepoints) do bytes[#bytes + 1] = utf8.encode(cp) end
        local text = table.concat(bytes)

        local expected = {}
        local current = {}
        for i, cp in ipairs(case.codepoints) do
          if case.boundaries[i] == "D" and #current > 0 then
            expected[#expected + 1] = table.concat(current)
            current = {}
          end
          current[#current + 1] = utf8.encode(cp)
        end
        if #current > 0 then expected[#expected + 1] = table.concat(current) end

        local actual = unicode.split(text)
        local same = #actual == #expected
        if same then
          for i = 1, #expected do
            if actual[i] ~= expected[i] then same = false end
          end
        end
        if not same then
          failed = failed + 1
          first_failure = first_failure or { index = index, text = text, expected = #expected, actual = #actual }
        end
      end
    end
    print(string.format("GraphemeBreakTest %s: %d cases, %d skipped (surrogates), %d failed",
      unicode.version, total, skipped, failed))
    if first_failure then
      print(string.format("  first failure at case %d: expected %d clusters, got %d",
        first_failure.index, first_failure.expected, first_failure.actual))
    end
    t.eq(failed, 0)
  end)
end)
