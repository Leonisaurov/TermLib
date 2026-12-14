-- Example external luamake extension: a language rule plus a manifest.
-- It is a plain Lua file included by the project (includes("ext/hello.lua")),
-- so it can live outside the project tree.
local ext = require("luamake.extension")

ext.declare{
  name = "acme.hello",
  version = "1.0.0",
  description = "Example external rule: a .hello file is C compiled into an object",
  requires = { "luamake>=0.3" },
  provides = { rules = { "acme.hello" } },
}

rule("acme.hello")
  set_extensions(".hello")
  -- Declare the object so the link step includes it.
  on_plan_file(function (target, sourcefile, opt)
    return { target:objectfile(sourcefile) }
  end)
  on_build_file(function (target, sourcefile, opt)
    local input = path.join(opt.projectdir, sourcefile)
    local output = path.join(opt.projectdir, target:objectfile(sourcefile))
    os.mkdir(path.directory(output))
    -- A .hello file is C source with its own extension.
    os.execv("gcc", { "-c", "-x", "c", input, "-o", output })
  end)
rule_end()
