set_project("demo")
set_version("0.1.0")
includes("sub/extra.lua")

target("lib")
    set_kind("static")
    add_files("lib/greet.c")

target("app")
    set_kind("binary")
    add_deps("lib")
    add_files("app/main.c")
    add_includedirs("lib")
