#!/usr/bin/env python3
"""Generate a controlled C project for the competitive benchmark.

Both Xmake and luamake read the same xmake.lua, so the workload is identical:
N translation units plus main.c, all compiled into one binary, with a shared
header so a header edit invalidates every unit.

Usage:
  python3 benchmarks/make_project.py [N] [DIR]
  # default: 60 sources in build/bench/projects/bench60
"""

import os
import sys

N = int(sys.argv[1]) if len(sys.argv) > 1 else 60
OUT = sys.argv[2] if len(sys.argv) > 2 else os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
    "build/bench/projects/bench%d" % N)

os.makedirs(os.path.join(OUT, "src"), exist_ok=True)

with open(os.path.join(OUT, "xmake.lua"), "w") as f:
    f.write('set_project("bench%d")\nset_version("1.0.0")\n\n'
            'target("bench")\n    set_kind("binary")\n'
            '    set_languages("c99")\n    add_files("src/*.c")\n' % N)

with open(os.path.join(OUT, "src", "common.h"), "w") as f:
    f.write("#ifndef BENCH_COMMON_H\n#define BENCH_COMMON_H\n"
            "int unit_0(int x);\n#endif\n")

with open(os.path.join(OUT, "src", "common.c"), "w") as f:
    f.write('#include "common.h"\nint unit_0(int x) { return x + 1; }\n')

calls = []
for i in range(1, N + 1):
    with open(os.path.join(OUT, "src", "unit_%d.c" % i), "w") as f:
        f.write('#include "common.h"\n'
                "int unit_%d(int x);\n"
                "int unit_%d(int x) { return unit_%d(x) + %d; }\n" % (i - 1, i, i - 1, i))
    calls.append("unit_%d" % i)

with open(os.path.join(OUT, "src", "main.c"), "w") as f:
    f.write("#include <stdio.h>\n#include \"common.h\"\n"
            + "".join("int unit_%d(int x);\n" % i for i in range(1, N + 1))
            + "int main(void) { int v = unit_0(0);\n"
            + "".join("    v = %s(v);\n" % c for c in calls)
            + '    printf("%d\\n", v); return 0; }\n')

print(OUT)
