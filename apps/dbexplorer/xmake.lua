set_project("dbexplorer")
set_version("0.1.0")

-- An independent consumer of TermLib: only the public API is used.
-- TERMLIB_SRC points at an installed or source copy of TermLib.
target("dbexplorer")
    set_kind("binary")
    add_files("main.lua")
    add_includedirs(os.getenv("TERMLIB_SRC") or "../../src", ".")
    set_outputdir("build/bin")
