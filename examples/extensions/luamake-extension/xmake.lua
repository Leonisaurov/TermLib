set_project("hello-extension")
set_version("1.0")

-- An extension is ordinary Lua included from the project; the manifest it
-- declares is validated when the project loads.
includes("ext/hello.lua")

target("app")
    set_kind("binary")
    add_rules("acme.hello")
    add_files("src/main.c", "src/greeting.hello")
    set_outputdir("build/bin")
