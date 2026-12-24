-- luamake.semver (real module): parsing, comparison and constraints.
local semver = require("luamake.semver")
local v = semver.parse("v1.2.3-alpha.1+build")
print(v.major, v.minor, v.patch, v.prerelease)
print(semver.parse("2.0") .major, semver.parse("2.0").minor, semver.parse("2.0").patch)
print(semver.parse("nope"))
print(semver.valid("1.0.0"), semver.valid("x"))
print(semver.compare("1.2.3", "1.10.0"), semver.compare("2.0.0", "2.0.0"), semver.compare("1.0.0-alpha", "1.0.0"))
for _, c in ipairs({ "1.2.3", ">=1.0.0 <2.0.0", "^1.2.0", "~1.2", "1.2.x", "*", ">2 || 1.2.3" }) do
  print(c, semver.satisfies("1.2.3", c))
end
print(semver.max_satisfying({ "1.0.0", "1.2.0", "1.2.3", "2.0.0" }, "~1.2"))
print(semver.max_satisfying({ "1.0.0" }, ">=2"))
