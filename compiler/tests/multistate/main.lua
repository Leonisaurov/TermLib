-- Entry of the multi-state AOT test.  It runs several times in the same
-- process, on independent runtime states, and one state is closed while
-- another still holds (and later runs) the same AOT program.  Every value
-- below is a string constant of this chunk: if the constant pools were
-- shared between states, closing the first state would leave the second
-- with dangling strings - a use-after-free the sanitizer sees.
local helper = require("helper")

local parts = { "alpha", "beta", "gamma" }
local joined = table.concat(parts, "-")
assert(joined == "alpha-beta-gamma", joined)
assert(helper.greet("state") == "hello state!", helper.greet("state"))

local counts = {}
for i, part in ipairs(parts) do counts[part] = #part + i end
assert(counts.alpha == 6 and counts.beta == 6 and counts.gamma == 8,
  ("%d %d %d"):format(counts.alpha, counts.beta, counts.gamma))

-- A closure keeps a constant alive past the call that created it.
local function suffix(tag) return joined .. ":" .. tag end
assert(suffix("tail") == "alpha-beta-gamma:tail")

print("multistate program ok " .. joined)
