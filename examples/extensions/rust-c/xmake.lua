set_project("rust-c-extension")
set_version("1.0")

-- The extension is a plain Lua script included by the project; it can live
-- anywhere (here next to xmake.lua, in a test it lives outside the project).
includes("extensions/rust.lua")

target("app")
    set_kind("binary")
    add_rules("rust.staticlib")
    add_files("src/main.c", "src/fast.rs")
    add_links("dl", "pthread", "m")
    set_outputdir("build/bin")
