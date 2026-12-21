-- TermLib project definition, executed by luamake (a build tool written in Lua).
-- The syntax is an xmake.lua subset, extended for pure-Lua targets.

set_project("termlib")
set_version("0.5.0-dev")
set_languages("lua5.1", "lua5.2", "lua5.3", "lua5.4", "lua5.5")

option("mode")
    set_default("release")
    set_values("debug", "release")
    set_description("build mode (debug adds -g -O0 to native targets)")
option_end()

-- added to package.path by generated launchers
add_includedirs("src")

target("termlib")
    set_kind("bundle")
    set_basedir("src")
    set_entrymodule("termlib")
    add_files("src/termlib/**.lua")
    set_outputdir("build/lib")
    set_default(true)

target("tests")
    set_kind("test")
    add_files("tests/run.lua")
    set_outputdir("build/tests")
    set_default(true)

-- one binary launcher per example
for _, example in ipairs({ "hello", "demo", "todo", "filemanager", "dashboard" }) do
    target(example)
        set_kind("binary")
        add_files("examples/" .. example .. ".lua")
        set_outputdir("build/bin")
end

target("studio")
    set_kind("binary")
    add_files("studio/main.lua")
    set_outputdir("build/bin")
    set_default(true)

target("docs")
    set_kind("phony")
    on_run(function()
        os.exec("lua bin/luamake check")
        print("docs check: all Lua files parse")
    end)
