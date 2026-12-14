add_repositories("..")
add_requires("acme.solar", "acme.gauge")

target("demo")
    set_kind("binary")
    add_files("main.lua")
    add_packages("acme.solar", "acme.gauge")
