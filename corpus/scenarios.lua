-- Differential corpus scenarios. Each entry is built twice: once by real
-- Xmake v3.1.3 and once by luamake, from the very same xmake.lua and sources.
-- Nothing is tailored per tool; xmake is the reference.

local HEADER = 'add_rules("mode.debug", "mode.release")\n'

local scenarios = {}

local function add(name, subset, xmake, files, opts)
  opts = opts or {}
  local all = {}
  for path, content in pairs(files or {}) do all[path] = content end
  all["xmake.lua"] = (opts.no_header and "" or HEADER) .. xmake
  scenarios[#scenarios + 1] = {
    name = name,
    subset = subset,
    files = all,
    targets = opts.targets or { "app" },
    run = opts.run,
    mode = opts.mode,
    expect = opts.expect,
    dir_suffix = opts.dir_suffix,
    config = opts.config,
    artifacts = opts.artifacts,
  }
end

local MAIN_42 = [[
#include <stdio.h>
int main(void) { printf("42\n"); return 0; }
]]

local function run42(target)
  return { { target = target or "app", output = "42" } }
end

-- ---------------------------------------------------------------------------
-- basic C/C++ subset
-- ---------------------------------------------------------------------------

add("c-binary", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/main.c")
]], { ["src/main.c"] = MAIN_42 }, { run = run42() })

add("c-static-lib-link", "basic", [[
target("mathx")
    set_kind("static")
    add_files("src/mathx.c")
    add_includedirs("src")

target("app")
    set_kind("binary")
    add_files("src/main.c")
    add_deps("mathx")
    add_includedirs("src")
]], {
  ["src/mathx.h"] = "int mathx_add(int a, int b);\n",
  ["src/mathx.c"] = '#include "mathx.h"\nint mathx_add(int a, int b) { return a + b; }\n',
  ["src/main.c"] = '#include <stdio.h>\n#include "mathx.h"\nint main(void) { printf("%d\\n", mathx_add(20, 22)); return 0; }\n',
}, { run = run42() })

add("cpp-binary", "basic", [[
target("app")
    set_kind("binary")
    set_languages("c++17")
    add_files("src/main.cpp")
]], {
  ["src/main.cpp"] = [[
#include <iostream>
#include <string>
int main() {
    std::string s = "4";
    s += "2";
    std::cout << s << std::endl;
    return 0;
}
]],
}, { run = run42() })

add("mixed-c-cpp", "basic", [[
target("clib")
    set_kind("static")
    add_files("src/cpart.c")

target("app")
    set_kind("binary")
    add_files("src/main.cpp")
    add_deps("clib")
]], {
  ["src/cpart.c"] = "int c_value(void) { return 42; }\n",
  ["src/main.cpp"] = [[
#include <iostream>
extern "C" int c_value(void);
int main() { std::cout << c_value() << std::endl; return 0; }
]],
}, { run = run42() })

add("include-propagation", "basic", [[
target("lib")
    set_kind("static")
    add_files("lib/lib.c")
    add_includedirs("include", { public = true })

target("app")
    set_kind("binary")
    add_files("src/main.c")
    add_deps("lib")
]], {
  ["include/lib.h"] = "int lib_value(void);\n",
  ["lib/lib.c"] = '#include "lib.h"\nint lib_value(void) { return 42; }\n',
  ["src/main.c"] = '#include <stdio.h>\n#include "lib.h"\nint main(void) { printf("%d\\n", lib_value()); return 0; }\n',
}, { run = run42() })

add("define-propagation", "basic", [[
target("config")
    set_kind("static")
    add_files("config/config.c")
    add_defines("CONFIG_VALUE=42")

target("app")
    set_kind("binary")
    add_files("src/main.c")
    add_deps("config")
]], {
  ["config/config.c"] = "int config_value(void) { return CONFIG_VALUE; }\n",
  ["src/main.c"] = [[
#include <stdio.h>
int config_value(void);
int main(void) { printf("%d\n", config_value()); return 0; }
]],
}, { run = run42() })

add("cflags", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/main.c")
    add_cflags("-DVALUE=42")
]], {
  ["src/main.c"] = '#include <stdio.h>\nint main(void) { printf("%d\\n", VALUE); return 0; }\n',
}, { run = run42() })

add("cxxflags", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/main.cpp")
    add_cxxflags("-DVALUE=42")
]], {
  ["src/main.cpp"] = '#include <iostream>\nint main() { std::cout << VALUE << std::endl; return 0; }\n',
}, { run = run42() })

add("glob-star", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/*.c")
]], {
  ["src/main.c"] = '#include <stdio.h>\nint helper(void);\nint main(void) { printf("%d\\n", helper()); return 0; }\n',
  ["src/helper.c"] = "int helper(void) { return 42; }\n",
}, { run = run42() })

add("glob-recursive", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/**.c")
]], {
  ["src/main.c"] = '#include <stdio.h>\nint deep(void);\nint main(void) { printf("%d\\n", deep()); return 0; }\n',
  ["src/util/deep.c"] = "int deep(void) { return 42; }\n",
}, { run = run42() })

add("glob-exclusion", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/*.c")
    remove_files("src/skip.c")
]], {
  ["src/main.c"] = '#include <stdio.h>\nint main(void) { printf("42\\n"); return 0; }\n',
  ["src/skip.c"] = "#error this file must be excluded\n",
}, { run = run42() })

add("multi-targets", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/main.c")

target("tool")
    set_kind("binary")
    add_files("src/tool.c")
]], {
  ["src/main.c"] = '#include <stdio.h>\nint main(void) { printf("42\\n"); return 0; }\n',
  ["src/tool.c"] = '#include <stdio.h>\nint main(void) { printf("tool\\n"); return 0; }\n',
}, { targets = { "app", "tool" }, run = { { target = "tool", output = "tool" } } })

add("multi-target-deps", "basic", [[
target("core")
    set_kind("static")
    add_files("core/core.c")

target("app")
    set_kind("binary")
    add_files("src/main.c")
    add_deps("core")
]], {
  ["core/core.c"] = "int core_value(void) { return 42; }\n",
  ["src/main.c"] = '#include <stdio.h>\nint core_value(void);\nint main(void) { printf("%d\\n", core_value()); return 0; }\n',
}, { run = run42() })

add("links-math", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/main.c")
    add_links("m")
]], {
  ["src/main.c"] = '#include <stdio.h>\n#include <math.h>\nint main(void) { printf("%d\\n", (int)sqrt(1764)); return 0; }\n',
}, { run = run42() })

add("mode-release-ndebug", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/main.c")
]], {
  ["src/main.c"] = [[
#include <stdio.h>
int main(void) {
#ifdef NDEBUG
    printf("release\n");
#else
    printf("debug\n");
#endif
    return 0;
}
]],
}, { mode = "release", run = { { target = "app", output = "release" } } })

add("mode-debug", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/main.c")
]], {
  ["src/main.c"] = [[
#include <stdio.h>
int main(void) {
#if defined(DEBUG) && !defined(NDEBUG)
    printf("debug\n");
#else
    printf("other\n");
#endif
    return 0;
}
]],
}, { mode = "debug", run = { { target = "app", output = "debug" } } })

add("option-conditional", "basic", [[
option("kind")
    set_default("a")
    set_values("a", "b")
option_end()

target("app")
    set_kind("binary")
    add_files("src/main.c")
    if get_config("kind") == "b" then
        add_defines("KIND_B")
    end
]], {
  ["src/main.c"] = [[
#include <stdio.h>
int main(void) {
#ifdef KIND_B
    printf("b\n");
#else
    printf("a\n");
#endif
    return 0;
}
]],
}, { config = { kind = "b" }, run = { { target = "app", output = "b" } } })

add("includes-subproject", "basic", [[
includes("sub/xmake.lua")

target("app")
    set_kind("binary")
    add_files("src/main.c")
    add_deps("sub")
]], {
  ["sub/xmake.lua"] = [[
target("sub")
    set_kind("static")
    add_files("sub.c")
]],
  ["sub/sub.c"] = "int sub_value(void) { return 42; }\n",
  ["src/main.c"] = '#include <stdio.h>\nint sub_value(void);\nint main(void) { printf("%d\\n", sub_value()); return 0; }\n',
}, { run = run42() })

add("static-only", "basic", [[
target("mylib")
    set_kind("static")
    add_files("src/lib.c")
]], {
  ["src/lib.c"] = "int lib(void) { return 1; }\n",
}, { targets = { "mylib" }, artifacts = true })

add("shared-only", "basic", [[
target("myshared")
    set_kind("shared")
    add_files("src/lib.c")
]], {
  ["src/lib.c"] = "int shared_value(void) { return 42; }\n",
}, { targets = { "myshared" } })

add("shared-run", "basic", [[
target("greet")
    set_kind("shared")
    add_files("greet.c")

target("app")
    set_kind("binary")
    add_files("main.c")
    add_deps("greet")
]], {
  ["greet.c"] = "const char *greet(void) { return \"42\"; }\n",
  ["main.c"] = '#include <stdio.h>\nconst char *greet(void);\nint main(void) { printf("%s\\n", greet()); return 0; }\n',
}, { run = run42() })

add("headeronly", "basic", [[
target("headers")
    set_kind("headeronly")
    add_headerfiles("include/*.h")
    add_includedirs("include", { public = true })
]], {
  ["include/only.h"] = "#define ONLY 42\n",
}, { targets = { "headers" }, artifacts = false })

add("c99", "basic", [[
target("app")
    set_kind("binary")
    set_languages("c99")
    add_files("src/main.c")
]], {
  ["src/main.c"] = [[
#include <stdio.h>
int main(void) {
    for (int i = 0; i < 2; i++) { /* C99 declaration + comment */
        if (i == 1) printf("42\n");
    }
    return 0;
}
]],
}, { run = run42() })

add("multi-source", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/*.c")
]], {
  ["src/main.c"] = '#include <stdio.h>\nint a(void); int b(void);\nint main(void) { printf("%d\\n", a() + b()); return 0; }\n',
  ["src/a.c"] = "int a(void) { return 40; }\n",
  ["src/b.c"] = "int b(void) { return 2; }\n",
}, { run = run42() })

add("spaces-path", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/main.c")
]], {
  ["src/main.c"] = MAIN_42,
}, { dir_suffix = "project with spaces", run = run42() })

add("unicode-path", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/main.c")
]], {
  ["src/main.c"] = MAIN_42,
}, { dir_suffix = "ñandú 日本", run = run42() })

add("no-mode-rules", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/main.c")
]], {
  ["src/main.c"] = MAIN_42,
}, { no_header = true, run = run42() })

add("target-dash-name", "basic", [[
target("my-app")
    set_kind("binary")
    add_files("src/main.c")
]], {
  ["src/main.c"] = MAIN_42,
}, { targets = { "my-app" }, run = { { target = "my-app", output = "42" } } })

add("nested-dirs", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/main.c", "lib/deep/util.c")
    add_includedirs("lib/deep")
]], {
  ["src/main.c"] = '#include <stdio.h>\n#include "util.h"\nint main(void) { printf("%d\\n", util_value()); return 0; }\n',
  ["lib/deep/util.h"] = "int util_value(void);\n",
  ["lib/deep/util.c"] = '#include "util.h"\nint util_value(void) { return 42; }\n',
}, { run = run42() })

add("defines-quoted", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/main.c")
    add_defines("GREETING=\"hi\"")
]], {
  ["src/main.c"] = '#include <stdio.h>\nint main(void) { printf("%s\\n", GREETING); return 0; }\n',
}, { run = { { target = "app", output = "hi" } } })

add("cpp-static-lib", "basic", [[
target("mathcpp")
    set_kind("static")
    set_languages("c++17")
    add_files("src/math.cpp")
    add_includedirs("src")

target("app")
    set_kind("binary")
    set_languages("c++17")
    add_files("src/main.cpp")
    add_deps("mathcpp")
    add_includedirs("src")
]], {
  ["src/math.hpp"] = "int twice(int n);\n",
  ["src/math.cpp"] = '#include "math.hpp"\nint twice(int n) { return n * 2; }\n',
  ["src/main.cpp"] = '#include <iostream>\n#include "math.hpp"\nint main() { std::cout << twice(21) << std::endl; return 0; }\n',
}, { run = run42() })

add("cpp-exe-links-c-lib", "basic", [[
target("clib")
    set_kind("static")
    add_files("clib/clib.c")

target("app")
    set_kind("binary")
    add_files("src/main.cpp")
    add_deps("clib")
]], {
  ["clib/clib.c"] = "int c_value(void) { return 42; }\n",
  ["src/main.cpp"] = [[
#include <iostream>
extern "C" int c_value(void);
int main() { std::cout << c_value() << std::endl; return 0; }
]],
}, { run = run42() })

add("toolchain-clang", "basic", [[
target("app")
    set_kind("binary")
    set_toolchains("clang")
    add_files("src/main.c")
]], {
  ["src/main.c"] = MAIN_42,
}, { run = run42() })

add("transitive-deps", "basic", [[
target("level1")
    set_kind("static")
    add_files("level1/l1.c")
    add_includedirs("level1", { public = true })

target("level2")
    set_kind("static")
    add_files("level2/l2.c")
    add_deps("level1")
    add_includedirs("level2", { public = true })

target("app")
    set_kind("binary")
    add_files("src/main.c")
    add_deps("level2")
]], {
  ["level1/l1.h"] = "int l1(void);\n",
  ["level1/l1.c"] = '#include "l1.h"\nint l1(void) { return 40; }\n',
  ["level2/l2.h"] = "int l2(void);\n",
  ["level2/l2.c"] = '#include "l2.h"\n#include "l1.h"\nint l2(void) { return l1() + 2; }\n',
  ["src/main.c"] = '#include <stdio.h>\n#include "l2.h"\nint main(void) { printf("%d\\n", l2()); return 0; }\n',
}, { run = run42() })

add("headers-in-files", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/*.c")
    add_headerfiles("src/*.h")
]], {
  ["src/main.c"] = MAIN_42,
  ["src/extra.h"] = "#define EXTRA 1\n",
}, { run = run42() })

add("add-files-table", "basic", [[
target("app")
    set_kind("binary")
    add_files({ "src/a.c", "src/b.c" })
]], {
  ["src/a.c"] = '#include <stdio.h>\nint b(void);\nint main(void) { printf("%d\\n", b()); return 0; }\n',
  ["src/b.c"] = "int b(void) { return 42; }\n",
}, { run = run42() })

add("pthread", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/main.c")
    add_links("pthread")
]], {
  ["src/main.c"] = [[
#include <stdio.h>
#include <pthread.h>
static int value = 0;
static void *worker(void *arg) { (void)arg; value = 42; return NULL; }
int main(void) {
    pthread_t thread;
    pthread_create(&thread, NULL, worker, NULL);
    pthread_join(thread, NULL);
    printf("%d\n", value);
    return 0;
}
]],
}, { run = run42() })

add("same-basename-dirs", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/**.c")
]], {
  ["src/a/util.c"] = "int util_a(void) { return 40; }\n",
  ["src/b/util.c"] = "int util_b(void) { return 2; }\n",
  ["src/main.c"] = '#include <stdio.h>\nint util_a(void); int util_b(void);\nint main(void) { printf("%d\\n", util_a() + util_b()); return 0; }\n',
}, { run = run42() })

add("release-config-2", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/main.c")
]], {
  ["src/main.c"] = MAIN_42,
}, { mode = "release", run = run42() })

add("invalid-c-syntax", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/main.c")
]], {
  ["src/main.c"] = "int main(void) { this is not C }\n",
}, { expect = "error" })

add("invalid-missing-source", "basic", [[
target("app")
    set_kind("binary")
    add_files("src/does-not-exist.c")
]], {}, { expect = "error" })

-- ---------------------------------------------------------------------------
-- advanced subset
-- ---------------------------------------------------------------------------

add("custom-rule", "advanced", [[
rule("mark")
    set_extensions(".c")
    on_build_file(function(target, sourcefile, opt)
        local objectfile = target:objectfile(sourcefile)
        os.mkdir(path.directory(objectfile))
        os.exec("gcc -c " .. sourcefile .. " -o " .. objectfile)
        target:add("objectfiles", objectfile)
    end)

target("app")
    set_kind("binary")
    add_files("src/main.c")
    add_rules("mark")
]], {
  ["src/main.c"] = MAIN_42,
}, { run = run42() })

add("before-build-hook", "advanced", [[
target("app")
    set_kind("binary")
    add_files("src/main.c")
    before_build(function(target)
        os.exec("echo hooked > hook.log")
    end)
]], {
  ["src/main.c"] = MAIN_42,
}, { run = run42() })

add("quotes-path", "advanced", [[
target("app")
    set_kind("binary")
    add_files("src/main.c")
]], {
  ["src/main.c"] = MAIN_42,
}, { dir_suffix = "it's a \"quoted\" dir", run = run42() })

add("meta-path", "advanced", [[
target("app")
    set_kind("binary")
    add_files("src/main.c")
]], {
  ["src/main.c"] = MAIN_42,
}, { dir_suffix = "meta $HOME; echo [x] & #1", run = run42() })

add("cpp17-features", "advanced", [[
target("app")
    set_kind("binary")
    set_languages("c++17")
    add_files("src/main.cpp")
]], {
  ["src/main.cpp"] = [[
#include <iostream>
#include <optional>
#include <string_view>
int main() {
    std::optional<int> v = 42;
    std::string_view sv = "value";
    std::cout << sv << "=" << *v << std::endl;
    return 0;
}
]],
}, { run = { { target = "app", output = "value=42" } } })

add("c11-features", "advanced", [[
target("app")
    set_kind("binary")
    set_languages("c11")
    add_files("src/main.c")
]], {
  ["src/main.c"] = [[
#include <stdio.h>
int main(void) {
    _Static_assert(sizeof(int) >= 2, "int");
    struct { int x; } s = { .x = 42 };
    printf("%d\n", s.x);
    return 0;
}
]],
}, { run = run42() })

return scenarios
