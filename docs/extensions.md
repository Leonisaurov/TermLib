# Extending luamake

luamake is extensible without modifying its core: a project includes plain
Lua scripts that register rules, modules, generators or tasks. The interfaces
below are public and stable enough for extensions that live outside this
repository.

## Where extensions live

An extension is a directory (or a single file) with ordinary Lua scripts:

```
my-extension/
  rules/rust.lua        -- rule("...") ... rule_end()
  modules/tools.lua     -- helper modules imported by the project
```

The project opts in with:

```lua
includes("path/to/my-extension/rules")      -- a directory loads its xmake.lua,
                                           -- or pass the .lua file directly
add_moduledirs("path/to/my-extension/modules")
```

`includes()` accepts absolute paths and paths relative to the including
script, so the extension does not need to be inside the project. This is
verified by `tests/test_native.lua` ("external extensions"): the Rust rule is
copied outside the project directory and included by absolute path.

## Language rules

A rule declares file extensions and hooks:

```lua
rule("rust.staticlib")
    set_extensions(".rs")
    -- Planning hook: declare what the rule will produce so the link command
    -- includes it and the rule task is ordered before the link.
    on_plan_file(function (target, sourcefile, opt)
        return { path.join(opt.projectdir, (target:objectfile(sourcefile):gsub("%.o$", ".a"))) }
    end)
    -- Build hook: replaces the default compile step for matching files.
    on_build_file(function (target, sourcefile, opt)
        local archive = path.join(opt.projectdir, (target:objectfile(sourcefile):gsub("%.o$", ".a")))
        os.mkdir(path.directory(archive))
        os.execv("rustc", { "--crate-type=staticlib", "--edition=2021",
                            "-O", "-o", archive, path.join(opt.projectdir, sourcefile) })
    end)
rule_end()
```

Then any target enables it with `add_rules("rust.staticlib")` and lists the
sources with `add_files("src/fast.rs")`.

Hook contract:

- `sourcefile` is relative to the project root, exactly as Xmake passes it.
- `opt.projectdir` is the absolute project root and `opt.project` the loaded
  project. Hooks run in luamake's own process, whose working directory is
  where luamake was invoked, so use `opt.projectdir` for shell commands.
- `on_plan_file` runs while the build is planned (no side effects should
  happen there); its return value is a list of extra link inputs.
- `on_build_file` runs as a build task; a rule replaces the default compile
  step for matching files, so the rule owns the artifact.
- `on_link` runs after the target is linked.

The complete worked example is `examples/extensions/rust-c/`.

## Modules and hooks

`add_moduledirs` makes Lua modules importable from `xmake.lua`:

```lua
add_moduledirs("ext/modules")
target("app")
    on_config("my.tools.configure")   -- function configure(target) in my/tools.lua
    after_build("my.tools.after_build")
```

A dotted name resolves to the longest existing file path plus fields, like
Xmake's `import()`: `my.tools.configure` is the `configure` function of
`my/tools.lua`. Hooks may also be plain functions.

## Generators

`add_generator` (a luamake extension, not an Xmake API) is the declarative
code-generation interface: inputs, outputs, a command or Lua callback, and an
optional signature. See [luamake.md](luamake.md#code-generators).

## Tasks

A project can define a named task with `task("name")` and run it with
`luamake name`; `on_run` hooks are supported. External scripts can also be
invoked directly from a rule or hook with `os.execv`.

## Toolchains

There is no toolchain plugin registry yet. An extension can drive any
external compiler from a rule (`os.execv`) and a target can select a compiler
through the supported toolchain settings (`CC`, `CXX`, `AR` or target
toolchain configuration). Treat this as driving a tool, not as semantic
compatibility with that ecosystem: luamake does not understand Rust, Go or
Zig dependencies, only the commands an extension issues.

## Package adapters

Package definitions are Xmake-style Lua files (see [luamake.md](luamake.md)).
A recipe that needs a foreign build system can call it through
`import("package.tools.<name>")`; the built-in adapters are cmake, make,
autoconf, meson and xmake, and every use is recorded in the install metadata
as interoperability.

## Manifests

An extension can declare itself so versions, requirements and provided names
are validated when the project loads:

```lua
-- ext/hello.lua, included from xmake.lua
local ext = require("luamake.extension")
ext.declare{
  name = "acme.hello",
  version = "1.0.0",
  requires = { "luamake>=0.3" },
  provides = { rules = { "acme.hello" }, modules = { "acme.tools" } },
}
```

After `Project:load()`, the declarations are validated (duplicate extension
names, two extensions providing the same rule/module/task, missing or
incompatible requirements, dependency cycles) and attached as
`project.extensions` for introspection. The manifest is metadata and
diagnostics, not a sandbox. A complete external example is
`examples/extensions/luamake-extension/`.

## Limits

- Extensions are trusted Lua: there is no sandbox between an extension and
  luamake.
- Hook cwd is the luamake process cwd, not the project root (use
  `opt.projectdir`).
- Rule tasks currently run on every build (no rule-level signature); their
  outputs participate in link invalidation.
