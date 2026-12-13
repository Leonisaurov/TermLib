-- External luamake extension: compile a Rust source into a static library and
-- link it into the current target.
--
-- This file lives outside luamake's core: a project opts in with
--   includes("extensions/rust.lua")
-- and any target can then use
--   add_files("src/fast.rs")
--
-- The rule replaces the default compile step for .rs files (luamake only
-- compiles C/C++/asm itself); the Rust toolchain is an ordinary external tool.
rule("rust.staticlib")
    set_extensions(".rs")
    -- Declare at planning time what the rule will produce, so the link
    -- command includes the archive and is ordered after the rule task.
    on_plan_file(function (target, sourcefile, opt)
        return { path.join(opt.projectdir, (target:objectfile(sourcefile):gsub("%.o$", ".a"))) }
    end)
    on_build_file(function (target, sourcefile, opt)
        local archive = path.join(opt.projectdir, (target:objectfile(sourcefile):gsub("%.o$", ".a")))
        os.mkdir(path.directory(archive))
        os.execv("rustc", {
            "--crate-type=staticlib",
            "--edition=2021",
            "-O",
            "-o", archive,
            path.join(opt.projectdir, sourcefile),
        })
    end)
rule_end()
