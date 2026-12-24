set_project("tasks")
set_version("0.1.0")
add_includedirs("src")
-- The TUI uses TermLib's public API. In the repository checkout the sibling
-- src/ is found automatically; outside it point TERMLIB_SRC at an installed
-- or copied TermLib source tree (see README.md).
add_includedirs(os.getenv("TERMLIB_SRC") or "../../../src")

target("tasks_core")
    set_kind("bundle")
    set_basedir("src")
    set_entrymodule("tasks")
    add_files("src/**.lua")
    set_outputdir("build/lib")

target("tasks")
    set_kind("binary")
    add_files("main.lua")
    add_deps("tasks_core")
    set_outputdir("build/bin")

target("tests")
    set_kind("test")
    add_files("tests/run.lua")
    add_deps("tasks_core")
    set_outputdir("build/tests")
