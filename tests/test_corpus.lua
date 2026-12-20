-- Regression tests for the corpus harness (corpus/harness.lua): path
-- resolution, outcome classification and the summary counters. The real
-- failures they encode: a doubled absolute clone path (run 50519693055) and
-- a Xmake-buildable denominator that counted projects only luamake built.
local t = require("harness")
local harness = require("corpus.harness")

t.describe("corpus harness paths", function()
  t.it("joins a relative clone directory to the root once", function()
    t.eq(harness.source_dir("/repo", { dir = "build/corpus/x" }, "default"),
      "/repo/build/corpus/x")
  end)

  t.it("uses an absolute clone directory as-is", function()
    t.eq(harness.source_dir("/repo", { dir = "/repo/build/corpus/x" }, "default"),
      "/repo/build/corpus/x")
    -- the bug of run 50519693055: /repo/repo/build/...
    t.ok(harness.source_dir("/repo", { dir = "/repo/build/corpus/x" }, "default")
      ~= "/repo//repo/build/corpus/x", "the root was prefixed twice")
  end)

  t.it("falls back to the default relative directory", function()
    t.eq(harness.source_dir("/repo", { name = "p" }, "build/corpus/p"),
      "/repo/build/corpus/p")
  end)
end)

t.describe("corpus harness classification", function()
  local function class(r) return harness.classify(r) end

  t.it("records infrastructure outcomes before any build", function()
    t.eq(class({ clone_error = "clone failed" }), "missing")
    t.eq(class({ missing = true }), "missing")
    t.eq(class({ checkout_mismatch = true, config = 0, build = 0, luamake = 0 }),
      "checkout-mismatch")
    t.eq(class({ copy_error = true }), "copy-error")
  end)

  t.it("separates configuration from build", function()
    t.eq(class({ config = 1, build = 0, luamake = 0 }), "xmake-config-fail")
    t.eq(class({ config = 124 }), "xmake-config-timeout")
    t.eq(class({ config = 0, build = 124, luamake = 0 }), "xmake-timeout")
    t.eq(class({ config = 0, build = nil }), "xmake-error")
  end)

  t.it("classifies real build outcomes", function()
    t.eq(class({ config = 0, build = 0, luamake = 0 }), "equivalent-build")
    t.eq(class({ config = 0, build = 0, luamake = 1 }), "incompatible")
    t.eq(class({ config = 0, build = 0, luamake = 124 }), "luamake-timeout")
    t.eq(class({ config = 0, build = 1, luamake = 0 }), "divergent")
    t.eq(class({ config = 0, build = 1, luamake = 1 }), "both-fail")
  end)
end)

t.describe("corpus harness summary", function()
  local results = {
    { class = "equivalent-build" },
    { class = "incompatible" },
    { class = "luamake-timeout" },
    { class = "divergent" },        -- luamake only: not Xmake-buildable
    { class = "both-fail" },
    { class = "xmake-timeout" },
    { class = "xmake-config-fail" },
    { class = "missing" },
    { class = "checkout-mismatch" },
  }
  local summary = harness.summarize(results)

  t.it("counts only projects the reference Xmake builds", function()
    t.eq(summary.xmake_buildable, 3, "equivalent + incompatible + luamake-timeout")
    t.eq(summary.luamake_built, 2, "equivalent + divergent")
  end)

  t.it("groups the outcomes", function()
    t.eq(summary.total, 9)
    t.eq(summary.infrastructure, 2)
    t.eq(summary.timeouts, 2)
    t.eq(summary.config_fail, 1)
    t.eq(summary.equivalent, 1)
    t.eq(summary.divergent, 1)
  end)

  t.it("an all-missing campaign has zero Xmake-buildable projects", function()
    local empty = harness.summarize({ { class = "missing" }, { class = "missing" } })
    t.eq(empty.xmake_buildable, 0)
    t.eq(empty.infrastructure, 2)
  end)
end)
