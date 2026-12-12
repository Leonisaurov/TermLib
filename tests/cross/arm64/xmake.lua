-- ARM64 cross-compilation demo for luamake.
--
-- The cross toolchain and sysroot are acquired locally (never installed
-- system-wide); see docs/portability.md. Run from the repository root:
--
--   PATH=$PWD/build/toolchains/arm64/root/usr/bin:$PATH \
--   ARM64_SYSROOT=$PWD/build/toolchains/arm64/root \
--   lua bin/luamake -P tests/cross/arm64 build
--
-- The app target's on_run goes through qemu-aarch64, so `luamake run app`
-- also works in the same environment.
set_project("arm64-demo")
set_version("0.1.0")

set_toolchains("aarch64-linux-gnu")

local sysroot = os.getenv("ARM64_SYSROOT")
if sysroot then
  add_cflags("--sysroot=" .. sysroot)
  add_ldflags("--sysroot=" .. sysroot)
end

target("mathlib")
    set_kind("static")
    add_files("src/mathlib.c")
    add_includedirs("src")

target("shared")
    set_kind("shared")
    add_files("src/shared.c")
    add_includedirs("src")

target("app")
    set_kind("binary")
    add_files("src/main.c", "src/helper.cpp")
    add_deps("mathlib")
    add_includedirs("src")
    add_links("m")
    on_run(function(t)
        local qemu = sysroot and ("qemu-aarch64 -L " .. sysroot .. "/usr/aarch64-linux-gnu ") or "qemu-aarch64 "
        os.exec(qemu .. t.project.rootdir .. "/" .. t:output_file())
    end)

target("hello_arm64")
    set_kind("binary")
    add_files("src/hello.c")
    set_default(true)
