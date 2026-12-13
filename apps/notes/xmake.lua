set_project("notes")
set_version("1.0.0")

-- An independent consumer of TermLib: it only uses the public API.
-- TERMLIB_SRC can point at an installed/source copy of TermLib instead of the
-- sibling checkout.
target("notes")
    set_kind("binary")
    add_files("main.lua")
    add_includedirs(os.getenv("TERMLIB_SRC") or "../../src")
    set_outputdir("build/bin")
